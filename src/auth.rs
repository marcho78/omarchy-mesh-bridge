use crate::config::{PeerEntry, PeerRole, ProfileConfig, SecurityConfig};
use crate::handlers::CommandTier;
use crate::radio::MeshMessage;
use crate::totp::verify_totp_step;
use rand::{rngs::OsRng, Rng};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use subtle::ConstantTimeEq;

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AuthState {
    #[serde(default)]
    pub last_totp_step_by_peer: HashMap<u32, i64>,
    #[serde(default)]
    pub failures_by_peer: HashMap<u32, u32>,
    #[serde(default)]
    pub locked_until_by_peer: HashMap<u32, u64>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum EnvelopeCheck {
    Allowed { label: String, role: PeerRole, profile: String },
    Drop(&'static str),
    Locked { remaining_sec: u64 },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum AuthDecision {
    Granted { method: &'static str },
    NeedsChallenge,
    Denied(&'static str),
}

pub struct PendingChallenge<T> {
    pub peer_id: u32,
    pub nonce: String,
    pub expires_at_ms: u64,
    pub payload: T,
}

#[derive(Debug)]
pub enum ChallengeOutcome<T> {
    Approved { method: &'static str, payload: T },
    Cancelled { payload: T },
    Denied(&'static str),
}

fn ct_eq_nonempty(a: &str, b: &str) -> bool {
    if a.is_empty() || a.len() != b.len() {
        return false;
    }
    bool::from(a.as_bytes().ct_eq(b.as_bytes()))
}

pub struct AuthGate<T = ()> {
    cfg: SecurityConfig,
    allowed_map: HashMap<u32, PeerEntry>,
    state: AuthState,
    challenges: HashMap<(u32, String), PendingChallenge<T>>,
}

impl<T> AuthGate<T> {
    pub fn new(cfg: SecurityConfig, state: AuthState) -> Self {
        let allowed_map = cfg
            .allowed_peers
            .iter()
            .cloned()
            .map(|p| (p.node_id, p))
            .collect();
        Self {
            cfg,
            allowed_map,
            state,
            challenges: HashMap::new(),
        }
    }

    pub fn update_config(&mut self, cfg: SecurityConfig) {
        self.allowed_map = cfg
            .allowed_peers
            .iter()
            .cloned()
            .map(|p| (p.node_id, p))
            .collect();
        // Drop any pending challenges belonging to peers that were just revoked or when paused
        if cfg.host_mode.eq_ignore_ascii_case("paused") {
            self.challenges.clear();
        } else {
            self.challenges
                .retain(|(peer_id, _), _| self.allowed_map.contains_key(peer_id));
        }
        self.cfg = cfg;
    }

    pub fn export_state(&self) -> AuthState {
        self.state.clone()
    }

    pub fn is_paused(&self) -> bool {
        self.cfg.host_mode.eq_ignore_ascii_case("paused")
    }

    pub fn host_mode(&self) -> &str {
        &self.cfg.host_mode
    }

    pub fn check_envelope(&self, msg: &MeshMessage, now_ms: u64) -> EnvelopeCheck {
        if msg.outgoing {
            return EnvelopeCheck::Drop("outgoing");
        }
        if self.cfg.require_dm && msg.is_channel {
            return EnvelopeCheck::Drop("public_channel_ignored");
        }
        let Some(peer) = self.allowed_map.get(&msg.peer_node_id) else {
            return EnvelopeCheck::Drop("peer_not_allowlisted");
        };
        if (self.cfg.require_pki_when_available || peer.require_pki) && msg.protocol == 1 && !msg.pki {
            return EnvelopeCheck::Drop("pki_required");
        }
        if let Some(&locked_until) = self.state.locked_until_by_peer.get(&msg.peer_node_id) {
            if locked_until > now_ms {
                let remaining_sec = (locked_until - now_ms).div_ceil(1000);
                return EnvelopeCheck::Locked { remaining_sec };
            }
        }
        EnvelopeCheck::Allowed {
            label: peer.label.clone(),
            role: peer.role,
            profile: peer.effective_profile_id().to_string(),
        }
    }

    fn secret_for_peer(&self, peer_id: u32) -> &str {
        if let Some(peer) = self.allowed_map.get(&peer_id) {
            if !peer.totp_secret.is_empty() {
                return &peer.totp_secret;
            }
        }
        &self.cfg.totp_secret
    }

    fn profile_for_peer(&self, peer_id: u32) -> Option<&ProfileConfig> {
        let peer = self.allowed_map.get(&peer_id)?;
        let id = peer.effective_profile_id();
        self.cfg.profiles.get(id)
    }

    /// Enforce host mode + per-device profile intersection (fail-closed if any profile is missing).
    pub fn check_policy(
        &self,
        peer_id: u32,
        tier: CommandTier,
        capability: &str,
        target: Option<&str>,
    ) -> Result<(), &'static str> {
        if self.is_paused() {
            return Err("bridge_paused");
        }
        let Some(peer) = self.allowed_map.get(&peer_id) else {
            return Err("peer_not_allowlisted");
        };
        // Backward-compatible reason code when a legacy readonly peer without an explicit profile attempts a write.
        if tier == CommandTier::Write && peer.role == PeerRole::Readonly && peer.profile.trim().is_empty() {
            return Err("forbidden_readonly_peer");
        }

        let Some(device_profile) = self.profile_for_peer(peer_id) else {
            return Err("profile_not_found");
        };
        if !device_profile.allows(capability, target) {
            return Err("forbidden_by_profile");
        }

        // If host_mode is "profile:<id>", intersect with the active host ceiling profile.
        if let Some(ceiling_id) = self.cfg.host_mode.strip_prefix("profile:") {
            let Some(ceiling_profile) = self.cfg.profiles.get(ceiling_id) else {
                return Err("host_profile_not_found");
            };
            if !ceiling_profile.allows(capability, target) {
                return Err("blocked_by_host_mode");
            }
        }
        Ok(())
    }

    fn record_failure(&mut self, peer_id: u32, now_ms: u64) -> bool {
        let count = self.state.failures_by_peer.entry(peer_id).or_insert(0);
        *count += 1;
        if *count >= self.cfg.max_failed_attempts {
            *count = 0;
            self.state
                .locked_until_by_peer
                .insert(peer_id, now_ms + self.cfg.lockout_sec * 1000);
            return true;
        }
        false
    }

    fn clear_failures(&mut self, peer_id: u32) {
        self.state.failures_by_peer.insert(peer_id, 0);
        self.state.locked_until_by_peer.remove(&peer_id);
    }

    pub fn verify_totp_with_replay_guard(&mut self, peer_id: u32, token: &str, now_ms: u64) -> AuthDecision {
        let matched_step = {
            let secret = self.secret_for_peer(peer_id);
            if secret.is_empty() {
                return AuthDecision::Denied("totp_not_configured");
            }
            verify_totp_step(secret, token, now_ms, 1)
        };
        let Some(matched_step) = matched_step else {
            let locked = self.record_failure(peer_id, now_ms);
            return AuthDecision::Denied(if locked { "locked_out" } else { "invalid_totp" });
        };
        if let Some(&prev_step) = self.state.last_totp_step_by_peer.get(&peer_id) {
            if matched_step <= prev_step {
                return AuthDecision::Denied("totp_replay_rejected");
            }
        }
        self.state.last_totp_step_by_peer.insert(peer_id, matched_step);
        self.clear_failures(peer_id);
        AuthDecision::Granted { method: "totp" }
    }

    pub fn authorize_action(
        &mut self,
        peer_id: u32,
        tier: CommandTier,
        capability: &str,
        target: Option<&str>,
        totp_token: Option<&str>,
        now_ms: u64,
    ) -> AuthDecision {
        if let Err(reason) = self.check_policy(peer_id, tier, capability, target) {
            return AuthDecision::Denied(reason);
        }
        if tier == CommandTier::Read && !self.cfg.require_totp_for_reads {
            return AuthDecision::Granted { method: "allowlisted_dm" };
        }
        if let Some(tok) = totp_token {
            return self.verify_totp_with_replay_guard(peer_id, tok, now_ms);
        }
        if tier == CommandTier::Write && !self.cfg.pin.is_empty() {
            return AuthDecision::NeedsChallenge;
        }
        AuthDecision::Denied("totp_required")
    }

    pub fn create_challenge(&mut self, peer_id: u32, payload: T, now_ms: u64) -> (String, u64) {
        self.prune_challenges(now_ms);
        let nonce = format!("{:04}", OsRng.gen_range(1000..10_000));
        let ttl_sec = self.cfg.challenge_ttl_sec;
        self.challenges.insert(
            (peer_id, nonce.clone()),
            PendingChallenge {
                peer_id,
                nonce: nonce.clone(),
                expires_at_ms: now_ms + ttl_sec * 1000,
                payload,
            },
        );
        (nonce, ttl_sec)
    }

    pub fn resolve_challenge(
        &mut self,
        peer_id: u32,
        nonce: &str,
        credential: &str,
        cancel: bool,
        now_ms: u64,
    ) -> ChallengeOutcome<T> {
        self.prune_challenges(now_ms);
        if self.is_paused() && !cancel {
            return ChallengeOutcome::Denied("bridge_paused");
        }
        let key = (peer_id, nonce.to_string());
        if !self.challenges.contains_key(&key) {
            return ChallengeOutcome::Denied("challenge_not_found_or_expired");
        }
        if cancel {
            let entry = self.challenges.remove(&key).unwrap();
            return ChallengeOutcome::Cancelled { payload: entry.payload };
        }

        if credential.len() == 6
            && credential.bytes().all(|b| b.is_ascii_digit())
            && !self.secret_for_peer(peer_id).is_empty()
        {
            match self.verify_totp_with_replay_guard(peer_id, credential, now_ms) {
                AuthDecision::Granted { .. } => {
                    let entry = self.challenges.remove(&key).unwrap();
                    return ChallengeOutcome::Approved {
                        method: "challenge+totp",
                        payload: entry.payload,
                    };
                }
                AuthDecision::Denied(r) => return ChallengeOutcome::Denied(r),
                AuthDecision::NeedsChallenge => return ChallengeOutcome::Denied("invalid_totp"),
            }
        }

        if !self.cfg.pin.is_empty() {
            if ct_eq_nonempty(credential, &self.cfg.pin) {
                self.clear_failures(peer_id);
                let entry = self.challenges.remove(&key).unwrap();
                return ChallengeOutcome::Approved {
                    method: "challenge+pin",
                    payload: entry.payload,
                };
            }
            let locked = self.record_failure(peer_id, now_ms);
            return ChallengeOutcome::Denied(if locked { "locked_out" } else { "invalid_pin" });
        }

        ChallengeOutcome::Denied("invalid_challenge_credential")
    }

    fn prune_challenges(&mut self, now_ms: u64) {
        self.challenges.retain(|_, v| v.expires_at_ms > now_ms);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::totp::{generate_totp_secret, totp_code};

    const PEER_A: u32 = 0x20edcf8f;
    const PEER_B: u32 = 0x14dc7ecb;

    fn sample_msg(peer_node_id: u32, is_channel: bool) -> MeshMessage {
        MeshMessage {
            seq_id: 1,
            peer_node_id,
            is_channel,
            outgoing: false,
            protocol: 1,
            pki: true,
            ..Default::default()
        }
    }

    #[test]
    fn blocks_channel_unlisted_replay_and_lockout() {
        let mut clock: u64 = 1_700_000_010_000;
        let secret = generate_totp_secret();
        let mut cfg = SecurityConfig::default();
        cfg.allowed_peers = vec![PeerEntry {
            node_id: PEER_A,
            node_id_hex: "!20edcf8f".into(),
            label: "T-Deck".into(),
            role: PeerRole::Owner,
            profile: "home-admin".into(),
            totp_secret: (*secret).clone(),
            require_pki: false,
            paired_at: None,
        }];
        cfg.pin = "7741".into();
        cfg.max_failed_attempts = 3;
        cfg.lockout_sec = 600;
        let mut gate: AuthGate<&'static str> = AuthGate::new(cfg, AuthState::default());

        assert_eq!(gate.check_envelope(&sample_msg(PEER_A, true), clock), EnvelopeCheck::Drop("public_channel_ignored"));
        assert_eq!(gate.check_envelope(&sample_msg(PEER_B, false), clock), EnvelopeCheck::Drop("peer_not_allowlisted"));

        let (c1, _) = totp_code(&secret, clock, 0).unwrap();
        assert_eq!(
            gate.authorize_action(PEER_A, CommandTier::Read, "modc:read", None, Some(&c1), clock),
            AuthDecision::Granted { method: "totp" }
        );

        // Exact replay 2s later rejected
        clock += 2_000;
        assert_eq!(
            gate.authorize_action(PEER_A, CommandTier::Read, "modc:read", None, Some(&c1), clock),
            AuthDecision::Denied("totp_replay_rejected")
        );

        // 2-step challenge fallback
        assert_eq!(
            gate.authorize_action(PEER_A, CommandTier::Write, "modc:apps", Some("jellyfin"), None, clock),
            AuthDecision::NeedsChallenge
        );
        let (nonce, _) = gate.create_challenge(PEER_A, "restart jellyfin", clock);
        assert!(matches!(gate.resolve_challenge(PEER_A, &nonce, "7741", false, clock), ChallengeOutcome::Approved { .. }));
        assert!(matches!(gate.resolve_challenge(PEER_A, &nonce, "7741", false, clock), ChallengeOutcome::Denied(_)));

        // 3 bad TOTPs lock the peer out
        assert_eq!(gate.authorize_action(PEER_A, CommandTier::Read, "modc:read", None, Some("000000"), clock), AuthDecision::Denied("invalid_totp"));
        assert_eq!(gate.authorize_action(PEER_A, CommandTier::Read, "modc:read", None, Some("000000"), clock), AuthDecision::Denied("invalid_totp"));
        assert_eq!(gate.authorize_action(PEER_A, CommandTier::Read, "modc:read", None, Some("000000"), clock), AuthDecision::Denied("locked_out"));
        assert!(matches!(gate.check_envelope(&sample_msg(PEER_A, false), clock), EnvelopeCheck::Locked { .. }));

        clock += 601_000;
        assert!(matches!(gate.check_envelope(&sample_msg(PEER_A, false), clock), EnvelopeCheck::Allowed { .. }));
    }

    #[test]
    fn enforces_profile_scopes_and_host_mode_ceiling_and_pause() {
        let mut clock: u64 = 1_700_000_010_000;
        let secret = generate_totp_secret();
        let mut cfg = SecurityConfig::default();
        cfg.allowed_peers = vec![PeerEntry {
            node_id: PEER_A,
            node_id_hex: "!20edcf8f".into(),
            label: "Go-Bag".into(),
            role: PeerRole::Owner,
            profile: "travel-gobag".into(),
            totp_secret: (*secret).clone(),
            require_pki: false,
            paired_at: None,
        }];
        let mut gate: AuthGate<()> = AuthGate::new(cfg.clone(), AuthState::default());

        let (c1, _) = totp_code(&secret, clock, 0).unwrap();
        // travel-gobag allows uptime task, denies modc:apps & unlisted tasks
        assert_eq!(
            gate.authorize_action(PEER_A, CommandTier::Write, "modc:apps", Some("jellyfin"), Some(&c1), clock),
            AuthDecision::Denied("forbidden_by_profile")
        );
        assert_eq!(
            gate.authorize_action(PEER_A, CommandTier::Write, "tasks:run", Some("evil-task"), Some(&c1), clock),
            AuthDecision::Denied("forbidden_by_profile")
        );
        assert_eq!(
            gate.authorize_action(PEER_A, CommandTier::Read, "tasks:run", Some("uptime"), Some(&c1), clock),
            AuthDecision::Granted { method: "totp" }
        );

        // Host mode ceiling to "observer" blocks omarchy:lock even though travel-gobag allows it
        clock += 31_000;
        let (c2, _) = totp_code(&secret, clock, 0).unwrap();
        cfg.host_mode = "profile:observer".into();
        gate.update_config(cfg.clone());
        assert_eq!(
            gate.authorize_action(PEER_A, CommandTier::Write, "omarchy:lock", None, Some(&c2), clock),
            AuthDecision::Denied("blocked_by_host_mode")
        );
        assert_eq!(
            gate.authorize_action(PEER_A, CommandTier::Read, "modc:read", None, Some(&c2), clock),
            AuthDecision::Granted { method: "totp" }
        );

        // Paused host mode blocks everything
        clock += 31_000;
        let (c3, _) = totp_code(&secret, clock, 0).unwrap();
        cfg.host_mode = "paused".into();
        gate.update_config(cfg);
        assert_eq!(
            gate.authorize_action(PEER_A, CommandTier::Read, "modc:read", None, Some(&c3), clock),
            AuthDecision::Denied("bridge_paused")
        );
    }
}
