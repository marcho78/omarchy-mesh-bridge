use crate::config::{format_node_id_hex, parse_node_id, AuthMode, Config, PeerEntry, PeerRole};
use crate::radio::MeshMessage;
use crate::totp::{build_totp_uri, generate_totp_secret};
use anyhow::{bail, Result};
use chrono::Utc;
use rand::{rngs::OsRng, RngCore};
use serde::Serialize;
use subtle::ConstantTimeEq;
use zeroize::Zeroizing;

const PAIR_ALPHABET: &[u8; 32] = b"ABCDEFGHJKLMNPQRSTUVWXYZ23456789";

pub fn generate_pairing_code() -> String {
    let mut bytes = [0u8; 8];
    OsRng.fill_bytes(&mut bytes);
    let mut raw = String::with_capacity(9);
    for (i, &b) in bytes.iter().enumerate() {
        if i == 4 {
            raw.push('-');
        }
        raw.push(PAIR_ALPHABET[(b & 31) as usize] as char);
    }
    raw
}

pub fn normalize_pairing_code(raw: &str) -> String {
    raw.chars()
        .filter(|c| c.is_ascii_alphanumeric())
        .map(|c| c.to_ascii_uppercase())
        .collect()
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PairingCandidate {
    pub node_id: u32,
    pub node_id_hex: String,
    pub sender: String,
    pub protocol: u8,
    pub pki: bool,
    pub rssi: f32,
    pub snr: f32,
    pub hops: u8,
}

#[derive(Debug)]
pub enum PairInspect {
    Matched(PairingCandidate),
    Ignored,
    BadCode { wrong: u32, max: u32 },
    AbortedTooManyBadCodes,
    Expired,
}

pub struct PairingSession {
    pub code: String,
    normalized_code: String,
    expires_at_ms: u64,
    pub max_wrong_attempts: u32,
    pub wrong_attempts: u32,
    closed: bool,
}

impl PairingSession {
    pub fn new(ttl_sec: u64, max_wrong_attempts: u32, now_ms: u64, code: Option<String>) -> Self {
        let code = code.unwrap_or_else(generate_pairing_code);
        let normalized_code = normalize_pairing_code(&code);
        let clamped_ttl = ttl_sec.clamp(30, 600);
        Self {
            code,
            normalized_code,
            expires_at_ms: now_ms + clamped_ttl * 1000,
            max_wrong_attempts: max_wrong_attempts.max(1),
            wrong_attempts: 0,
            closed: false,
        }
    }

    pub fn remaining_sec(&self, now_ms: u64) -> u64 {
        if self.closed || now_ms >= self.expires_at_ms {
            0
        } else {
            (self.expires_at_ms - now_ms).div_ceil(1000)
        }
    }

    pub fn is_open(&mut self, now_ms: u64) -> bool {
        if self.closed {
            return false;
        }
        if now_ms >= self.expires_at_ms {
            self.closed = true;
            return false;
        }
        true
    }

    pub fn inspect_message(&mut self, msg: &MeshMessage, now_ms: u64) -> PairInspect {
        if !self.is_open(now_ms) {
            return PairInspect::Expired;
        }
        if msg.outgoing || msg.is_channel || msg.peer_node_id == 0 {
            return PairInspect::Ignored;
        }

        let tokens: Vec<&str> = msg.text.split_whitespace().collect();
        if tokens.len() != 2 {
            return PairInspect::Ignored;
        }
        let verb = tokens[0].trim_start_matches('/').to_ascii_lowercase();
        if verb != "pair" {
            return PairInspect::Ignored;
        }

        let supplied = normalize_pairing_code(tokens[1]);
        let ok = supplied.len() == self.normalized_code.len()
            && bool::from(supplied.as_bytes().ct_eq(self.normalized_code.as_bytes()));

        if !ok {
            self.wrong_attempts += 1;
            if self.wrong_attempts >= self.max_wrong_attempts {
                self.closed = true;
                return PairInspect::AbortedTooManyBadCodes;
            }
            return PairInspect::BadCode {
                wrong: self.wrong_attempts,
                max: self.max_wrong_attempts,
            };
        }

        // Single-use: immediately close pairing window on valid match!
        self.closed = true;
        PairInspect::Matched(PairingCandidate {
            node_id: msg.peer_node_id,
            node_id_hex: format_node_id_hex(msg.peer_node_id),
            sender: msg.sender.clone(),
            protocol: msg.protocol,
            pki: msg.pki,
            rssi: msg.rssi,
            snr: msg.snr,
            hops: msg.hops,
        })
    }
}

pub struct CommittedPair {
    pub peer: PeerEntry,
    pub totp_secret: Zeroizing<String>,
    pub otpauth_uri: String,
}

pub fn commit_paired_peer(
    cfg: &mut Config,
    candidate: &PairingCandidate,
    label: Option<&str>,
    role: PeerRole,
    profile: Option<&str>,
    require_pki: bool,
    auth_mode: AuthMode,
) -> CommittedPair {
    let chosen_label = label
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .or_else(|| (!candidate.sender.trim().is_empty()).then_some(candidate.sender.trim()))
        .unwrap_or(&candidate.node_id_hex)
        .to_string();

    let chosen_profile = profile
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string)
        .unwrap_or_default();

    let totp_secret = generate_totp_secret();
    let entry = PeerEntry {
        node_id: candidate.node_id,
        node_id_hex: candidate.node_id_hex.clone(),
        label: chosen_label.clone(),
        role,
        profile: chosen_profile,
        totp_secret: (*totp_secret).clone(),
        require_pki: require_pki || auth_mode == AuthMode::PkiTrusted,
        auth_mode,
        paired_at: Some(Utc::now().to_rfc3339()),
    };

    if let Some(slot) = cfg.security.allowed_peers.iter_mut().find(|p| p.node_id == candidate.node_id) {
        *slot = entry.clone();
    } else {
        cfg.security.allowed_peers.push(entry.clone());
    }

    let account = format!("{} ({})", chosen_label, candidate.node_id_hex);
    let otpauth_uri = build_totp_uri(&totp_secret, &account, "OmarchyMeshBridge");
    CommittedPair {
        peer: entry,
        totp_secret,
        otpauth_uri,
    }
}

pub fn revoke_paired_peer(cfg: &mut Config, node_id_raw: &str) -> Result<u32> {
    let Some(target) = parse_node_id(node_id_raw) else {
        bail!("Invalid node ID '{}'", node_id_raw);
    };
    let before = cfg.security.allowed_peers.len();
    cfg.security.allowed_peers.retain(|p| p.node_id != target);
    if cfg.security.allowed_peers.len() == before {
        bail!("No paired device found matching '{}'", node_id_raw);
    }
    Ok(target)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pairing_code_and_session_guards() {
        let code = generate_pairing_code();
        assert_eq!(code.len(), 9);
        assert_eq!(&code[4..5], "-");

        let mut clock = 1_700_000_000_000u64;
        let mut s = PairingSession::new(120, 3, clock, Some("K7M9-P4X2".into()));
        // Public channel ignored
        let pub_msg = MeshMessage { is_channel: true, peer_node_id: 0x20edcf8f, text: "PAIR K7M9-P4X2".into(), ..Default::default() };
        assert!(matches!(s.inspect_message(&pub_msg, clock), PairInspect::Ignored));

        // Valid DM matches & closes window
        let dm = MeshMessage { is_channel: false, peer_node_id: 0x20edcf8f, sender: "Marcho".into(), text: "pair k7m9p4x2".into(), ..Default::default() };
        assert!(matches!(s.inspect_message(&dm, clock), PairInspect::Matched(_)));
        assert!(!s.is_open(clock));

        // 3 wrong codes abort
        let mut s2 = PairingSession::new(120, 3, clock, Some("ABCD-2345".into()));
        let bad = MeshMessage { is_channel: false, peer_node_id: 0x14dc7ecb, text: "PAIR WWWW-1111".into(), ..Default::default() };
        assert!(matches!(s2.inspect_message(&bad, clock), PairInspect::BadCode { wrong: 1, max: 3 }));
        assert!(matches!(s2.inspect_message(&bad, clock), PairInspect::BadCode { wrong: 2, max: 3 }));
        assert!(matches!(s2.inspect_message(&bad, clock), PairInspect::AbortedTooManyBadCodes));

        // Expiry
        let mut s3 = PairingSession::new(60, 3, clock, Some("EFGH-6789".into()));
        clock += 61_000;
        assert!(matches!(s3.inspect_message(&dm, clock), PairInspect::Expired));
    }
}
