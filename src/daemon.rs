use crate::auth::{AuthDecision, AuthGate, AuthState, ChallengeOutcome, EnvelopeCheck};
use crate::config::{format_node_id_hex, load_config, load_tasks_file, save_secure_json, Config, OmarchyConfig};
use crate::formatter::split_lora_reply;
use crate::handlers::{ActionPlan, CommandTier, Handler};
use crate::parser::{parse_command_message, ParsedInput};
use crate::radio::{MeshMessage, RadioAdapter};
use anyhow::Result;
use chrono::Utc;
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::collections::HashMap;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::{Arc, RwLock};
use std::time::{SystemTime, UNIX_EPOCH};

const MENU_PAGE_SIZE: usize = 6;
const SUGGESTION_TTL_MS: u64 = 120_000;

#[derive(Debug, Clone)]
struct MenuItem {
    label: String,
    verb: String,
    args: Vec<String>,
}

fn edit_distance(a: &str, b: &str) -> usize {
    let a: Vec<char> = a.chars().collect();
    let b: Vec<char> = b.chars().collect();
    let mut prev: Vec<usize> = (0..=b.len()).collect();
    let mut curr = vec![0usize; b.len() + 1];
    for (i, &ca) in a.iter().enumerate() {
        curr[0] = i + 1;
        for (j, &cb) in b.iter().enumerate() {
            let cost = usize::from(ca != cb);
            curr[j + 1] = (prev[j + 1] + 1).min(curr[j] + 1).min(prev[j] + cost);
        }
        std::mem::swap(&mut prev, &mut curr);
    }
    prev[b.len()]
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct PersistedState {
    #[serde(default)]
    seeded: bool,
    #[serde(default)]
    last_seq_id: u64,
    #[serde(default)]
    auth: AuthState,
    #[serde(default)]
    updated_at: Option<String>,
}

pub fn system_now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

fn read_mtime_ns(path: &Path) -> Option<u128> {
    fs::metadata(path)
        .ok()?
        .modified()
        .ok()?
        .duration_since(UNIX_EPOCH)
        .ok()
        .map(|d| d.as_nanos())
}

pub struct BridgeDaemon {
    config: Config,
    config_path: Option<PathBuf>,
    config_mtime_ns: Option<u128>,
    omarchy_shared: Option<Arc<RwLock<OmarchyConfig>>>,
    radio: Arc<dyn RadioAdapter>,
    handlers: Vec<Box<dyn Handler>>,
    auth: AuthGate<ActionPlan>,
    last_seq_id: u64,
    seeded: bool,
    menu_page_by_peer: HashMap<u32, usize>,
    pending_suggestions: HashMap<u32, (u64, Vec<MenuItem>)>,
}

impl BridgeDaemon {
    pub fn new(
        config: Config,
        config_path: Option<PathBuf>,
        radio: Arc<dyn RadioAdapter>,
        handlers: Vec<Box<dyn Handler>>,
    ) -> Self {
        let state = Self::load_state(&config.resolved_state_file());
        let config_mtime_ns = config_path.as_deref().and_then(read_mtime_ns);
        let auth = AuthGate::new(config.security.clone(), state.auth);
        Self {
            config,
            config_path,
            config_mtime_ns,
            omarchy_shared: None,
            radio,
            handlers,
            auth,
            last_seq_id: state.last_seq_id,
            seeded: state.seeded,
            menu_page_by_peer: HashMap::new(),
            pending_suggestions: HashMap::new(),
        }
    }

    pub fn with_omarchy_shared(mut self, shared: Arc<RwLock<OmarchyConfig>>) -> Self {
        self.omarchy_shared = Some(shared);
        self
    }

    fn load_state(path: &Path) -> PersistedState {
        fs::read_to_string(path)
            .ok()
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or_default()
    }

    fn persist_state(&self) {
        let state_path = self.config.resolved_state_file();
        let snapshot = PersistedState {
            seeded: self.seeded,
            last_seq_id: self.last_seq_id,
            auth: self.auth.export_state(),
            updated_at: Some(Utc::now().to_rfc3339()),
        };
        if let Err(err) = save_secure_json(&state_path, &snapshot) {
            eprintln!("[bridge] failed to persist state: {}", err);
        }
    }

    fn audit(&self, event: serde_json::Value) {
        let audit_path = self.config.resolved_audit_file();
        if let Some(parent) = audit_path.parent() {
            let _ = fs::create_dir_all(parent);
            let _ = fs::set_permissions(parent, fs::Permissions::from_mode(0o700));
        }
        let mut record = event;
        if let Some(obj) = record.as_object_mut() {
            obj.insert("ts".into(), json!(Utc::now().to_rfc3339()));
        }
        if let Ok(mut f) = OpenOptions::new()
            .create(true)
            .append(true)
            .mode(0o600)
            .open(&audit_path)
        {
            let _ = writeln!(f, "{}", record);
        }
    }

    pub fn reload_security_if_changed(&mut self) -> bool {
        let Some(ref path) = self.config_path else {
            return false;
        };
        let next_mtime = read_mtime_ns(path);
        if next_mtime.is_none() || next_mtime == self.config_mtime_ns {
            return false;
        }
        match load_config(path) {
            Ok(next_cfg) => {
                let peer_count = next_cfg.security.allowed_peers.len();
                self.auth.update_config(next_cfg.security.clone());
                self.config.security = next_cfg.security;
                self.config.omarchy = next_cfg.omarchy.clone();
                if let Some(ref shared) = self.omarchy_shared {
                    if let Ok(mut guard) = shared.write() {
                        *guard = next_cfg.omarchy;
                    }
                }
                self.config_mtime_ns = next_mtime;
                self.audit(json!({ "outcome": "config_reloaded", "peers": peer_count }));
                println!("[bridge] Reloaded security config ({} paired peer(s))", peer_count);
                true
            }
            Err(err) => {
                eprintln!("[bridge] config reload failed (keeping prior config): {}", err);
                false
            }
        }
    }

    /// Build the deterministic speed-dial menu for `peer_id`, strictly filtered by the peer's
    /// active profile, host mode ceiling, and enabled host features.
    fn build_speed_dial_menu(&self, peer_id: u32) -> Vec<MenuItem> {
        let mut items: Vec<MenuItem> = Vec::new();

        // Slot 1: status (always first if readable)
        let status_cap = if self.config.modc.enabled { "modc:read" } else { "omarchy:read" };
        if self.auth.check_policy(peer_id, CommandTier::Read, status_cap, None).is_ok() {
            items.push(MenuItem { label: "status".into(), verb: "status".into(), args: vec![] });
        }

        // Next slots: allowlisted apps & commands from tasks.json (sorted alphabetically by key)
        if self.config.omarchy.enabled {
            let tasks = load_tasks_file(&self.config.resolved_tasks_file()).tasks;
            for (name, def) in tasks {
                let tier = if def.tier.eq_ignore_ascii_case("read") {
                    CommandTier::Read
                } else {
                    CommandTier::Write
                };
                if self.auth.check_policy(peer_id, tier, "tasks:run", Some(&name)).is_ok() {
                    items.push(MenuItem {
                        label: name.clone(),
                        verb: "run".into(),
                        args: vec![name],
                    });
                }
            }

            // Everyday desktop controls
            let built_ins: &[(&str, bool, CommandTier, &str)] = &[
                ("lock", self.config.omarchy.allow_lock, CommandTier::Write, "omarchy:lock"),
                ("mute", self.config.omarchy.allow_controls, CommandTier::Write, "omarchy:controls"),
                ("dnd", self.config.omarchy.allow_controls, CommandTier::Write, "omarchy:controls"),
                ("nightlight", self.config.omarchy.allow_controls, CommandTier::Write, "omarchy:controls"),
                ("battery", true, CommandTier::Read, "omarchy:read"),
                ("theme", true, CommandTier::Read, "omarchy:read"),
            ];
            for &(label, enabled, tier, cap) in built_ins {
                if enabled && self.auth.check_policy(peer_id, tier, cap, None).is_ok() {
                    items.push(MenuItem {
                        label: label.into(),
                        verb: label.into(),
                        args: vec![],
                    });
                }
            }
        }

        if self.config.modc.enabled
            && self.auth.check_policy(peer_id, CommandTier::Read, "modc:read", None).is_ok()
        {
            for verb in ["apps", "vms", "backups"] {
                items.push(MenuItem { label: verb.into(), verb: verb.into(), args: vec![] });
            }
        }

        items
    }

    fn format_menu_page(items: &[MenuItem], page_1based: usize) -> (String, usize) {
        if items.is_empty() {
            return ("No commands allowed for this profile.".into(), 1);
        }
        let total_pages = items.len().div_ceil(MENU_PAGE_SIZE);
        let page = page_1based.clamp(1, total_pages);
        let start = (page - 1) * MENU_PAGE_SIZE;
        let end = (start + MENU_PAGE_SIZE).min(items.len());
        let list = items[start..end]
            .iter()
            .enumerate()
            .map(|(i, item)| format!("{}:{}", start + i + 1, item.label))
            .collect::<Vec<_>>()
            .join(" ");
        let footer = if total_pages > 1 {
            format!("Reply 1-{} or 'more' ({}/{})", items.len(), page, total_pages)
        } else {
            format!("Reply 1-{}", items.len())
        };
        (format!("{}\n{}", list, footer), page)
    }

    fn suggest_matches(&self, peer_id: u32, query: &str) -> Vec<MenuItem> {
        let q = query.trim().to_ascii_lowercase();
        if q.is_empty() {
            return Vec::new();
        }
        let menu = self.build_speed_dial_menu(peer_id);
        let mut scored: Vec<(usize, MenuItem)> = Vec::new();
        for item in menu {
            let lbl = item.label.to_ascii_lowercase();
            if lbl.contains(&q) || q.contains(&lbl) {
                scored.push((0, item));
            } else {
                let d = edit_distance(&q, &lbl);
                let max_d = if q.len() >= 5 { 2 } else { 1 };
                if d <= max_d {
                    scored.push((d, item));
                }
            }
        }
        scored.sort_by_key(|(score, _)| *score);
        scored.into_iter().take(4).map(|(_, item)| item).collect()
    }

    fn resolve_action(&self, verb: &str, args: &[String]) -> Option<ActionPlan> {
        if verb == "help" {
            let modc_on = self.config.modc.enabled;
            return Some(ActionPlan {
                handler_name: "core",
                tier: CommandTier::Read,
                capability: "core:help",
                target: None,
                summary: "help".into(),
                run: Box::new(move || {
                    Box::pin(async move {
                        if modc_on {
                            Ok("Send '?' for numbered menu, or: status, open <app>, lock, mute, dnd, notify <msg>, apps, vms, tasks, auth <totp>".into())
                        } else {
                            Ok("Send '?' for numbered menu, or: status, open <app>, lock, mute, dnd, night, bat, notify <msg>, tasks, auth <totp>".into())
                        }
                    })
                }),
            });
        }
        for h in &self.handlers {
            if let Some(plan) = h.resolve(verb, args) {
                return Some(plan);
            }
        }
        None
    }

    async fn send_reply(&self, peer_id: u32, text: &str) -> Result<Vec<String>> {
        let chunks = split_lora_reply(
            text,
            self.config.radio.max_reply_bytes,
            self.config.radio.max_reply_chunks,
        );
        for chunk in &chunks {
            self.radio.send_direct_message(peer_id, chunk).await?;
        }
        Ok(chunks)
    }

    pub async fn process_message(&mut self, msg: &MeshMessage, now_ms: u64) -> Result<()> {
        match self.auth.check_envelope(msg, now_ms) {
            EnvelopeCheck::Drop(reason) => {
                self.audit(json!({
                    "outcome": "drop",
                    "reason": reason,
                    "seqId": msg.seq_id,
                    "peer": format_node_id_hex(msg.peer_node_id),
                    "isChannel": msg.is_channel,
                }));
                return Ok(());
            }
            EnvelopeCheck::Locked { remaining_sec } => {
                self.audit(json!({
                    "outcome": "drop",
                    "reason": format!("peer_locked_{}s", remaining_sec),
                    "peer": format_node_id_hex(msg.peer_node_id),
                }));
                return Ok(());
            }
            EnvelopeCheck::Allowed { .. } => {}
        }

        let peer_id = msg.peer_node_id;
        let Some(parsed) = parse_command_message(&msg.text) else {
            return Ok(());
        };

        match parsed {
            ParsedInput::Confirm { nonce, credential } => {
                let res = self.auth.resolve_challenge(peer_id, &nonce, &credential, false, now_ms);
                self.persist_state();
                match res {
                    ChallengeOutcome::Approved { method, payload } => {
                        if let Err(reason) = self.auth.check_policy(
                            peer_id,
                            payload.tier,
                            payload.capability,
                            payload.target.as_deref(),
                        ) {
                            self.audit(json!({ "outcome": "deny", "reason": reason, "peer": format_node_id_hex(peer_id), "kind": "confirm_policy" }));
                            self.send_reply(peer_id, &format!("DENIED: {}", reason)).await?;
                        } else {
                            self.execute_action(peer_id, payload, method).await?;
                        }
                    }
                    ChallengeOutcome::Denied(reason) => {
                        self.audit(json!({ "outcome": "deny", "reason": reason, "peer": format_node_id_hex(peer_id), "kind": "confirm" }));
                        self.send_reply(peer_id, &format!("DENIED: {}", reason)).await?;
                    }
                    ChallengeOutcome::Cancelled { .. } => {}
                }
                return Ok(());
            }
            ParsedInput::Cancel { nonce } => {
                let res = self.auth.resolve_challenge(peer_id, &nonce, "", true, now_ms);
                self.persist_state();
                match res {
                    ChallengeOutcome::Cancelled { payload } => {
                        self.audit(json!({ "outcome": "cancelled", "peer": format_node_id_hex(peer_id), "summary": payload.summary }));
                        self.send_reply(peer_id, &format!("Cancelled: {}", payload.summary)).await?;
                    }
                    ChallengeOutcome::Denied(reason) => {
                        self.send_reply(peer_id, &format!("DENIED: {}", reason)).await?;
                    }
                    ChallengeOutcome::Approved { .. } => {}
                }
                return Ok(());
            }
            ParsedInput::Command { totp, mut verb, mut args } => {
                // Built-in timed session commands: "auth <totp>", "unlock <totp>", "<totp> auth", and "logout" / "bye" / "relock".
                if matches!(verb.as_str(), "auth" | "unlock") {
                    let code = totp.as_deref().or_else(|| args.first().map(String::as_str)).unwrap_or("");
                    if code.len() != 6 || !code.bytes().all(|b| b.is_ascii_digit()) {
                        self.send_reply(peer_id, "Usage: auth <6-digit-totp>").await?;
                        return Ok(());
                    }
                    let res = self.auth.unlock_session(peer_id, code, now_ms);
                    self.persist_state();
                    match res {
                        Ok(ttl_sec) => {
                            let mins = (ttl_sec / 60).max(1);
                            self.audit(json!({ "outcome": "ok", "authMethod": "totp", "peer": format_node_id_hex(peer_id), "summary": format!("session unlocked ({}m)", mins) }));
                            self.send_reply(
                                peer_id,
                                &format!("OK: unlocked for {}m (send '?' for menu, 'logout' to lock)", mins),
                            )
                            .await?;
                        }
                        Err(reason) => {
                            self.audit(json!({ "outcome": "deny", "reason": reason, "peer": format_node_id_hex(peer_id), "verb": verb }));
                            self.send_reply(peer_id, &format!("DENIED: {}", reason)).await?;
                        }
                    }
                    return Ok(());
                }
                if matches!(verb.as_str(), "logout" | "bye" | "relock") {
                    let was_open = self.auth.lock_session(peer_id);
                    self.persist_state();
                    self.audit(json!({ "outcome": "ok", "peer": format_node_id_hex(peer_id), "summary": "session locked" }));
                    let msg_out = if was_open {
                        "OK: session locked"
                    } else {
                        "OK: no active session"
                    };
                    self.send_reply(peer_id, msg_out).await?;
                    return Ok(());
                }

                // Speed-dial menu over LoRa: "?", "menu", "m", "more", "next"
                if matches!(verb.as_str(), "?" | "menu" | "m" | "more" | "next") {
                    if self.auth.is_paused() {
                        self.audit(json!({ "outcome": "deny", "reason": "bridge_paused", "peer": format_node_id_hex(peer_id), "verb": verb }));
                        self.send_reply(peer_id, "DENIED: bridge_paused").await?;
                        return Ok(());
                    }
                    self.pending_suggestions.remove(&peer_id);
                    let items = self.build_speed_dial_menu(peer_id);
                    let total_pages = items.len().max(1).div_ceil(MENU_PAGE_SIZE);
                    let target_page = if matches!(verb.as_str(), "more" | "next") {
                        let prev = self.menu_page_by_peer.get(&peer_id).copied().unwrap_or(1);
                        if prev >= total_pages { 1 } else { prev + 1 }
                    } else {
                        args.first()
                            .and_then(|s| s.parse::<usize>().ok())
                            .unwrap_or(1)
                    };
                    let (reply, actual_page) = Self::format_menu_page(&items, target_page);
                    self.menu_page_by_peer.insert(peer_id, actual_page);
                    self.audit(json!({ "outcome": "ok", "peer": format_node_id_hex(peer_id), "summary": format!("menu page {}/{}", actual_page, total_pages) }));
                    self.send_reply(peer_id, &reply).await?;
                    return Ok(());
                }

                // Speed-dial / disambiguation numeric pick: "1", "2", ... (or "<totp> 2")
                if args.is_empty() && !verb.is_empty() && verb.bytes().all(|b| b.is_ascii_digit()) {
                    if let Ok(slot) = verb.parse::<usize>() {
                        let mut picked: Option<MenuItem> = None;
                        if let Some((exp, list)) = self.pending_suggestions.get(&peer_id) {
                            if *exp > now_ms && slot >= 1 && slot <= list.len() {
                                picked = Some(list[slot - 1].clone());
                                self.pending_suggestions.remove(&peer_id);
                            } else if *exp <= now_ms {
                                self.pending_suggestions.remove(&peer_id);
                            }
                        }
                        if picked.is_none() {
                            let menu = self.build_speed_dial_menu(peer_id);
                            if slot >= 1 && slot <= menu.len() {
                                picked = Some(menu[slot - 1].clone());
                            } else {
                                self.send_reply(peer_id, &format!("Slot #{} not found. Send '?' for menu.", slot))
                                    .await?;
                                return Ok(());
                            }
                        }
                        if let Some(item) = picked {
                            verb = item.verb;
                            args = item.args;
                        }
                    }
                }

                let Some(action) = self.resolve_action(&verb, &args) else {
                    let suggestions = self.suggest_matches(peer_id, &verb);
                    self.audit(json!({ "outcome": "unknown_cmd", "peer": format_node_id_hex(peer_id), "verb": verb }));
                    if !suggestions.is_empty() {
                        let choices = suggestions
                            .iter()
                            .enumerate()
                            .map(|(i, item)| format!("{}:{}", i + 1, item.label))
                            .collect::<Vec<_>>()
                            .join(" ");
                        let count = suggestions.len();
                        self.pending_suggestions
                            .insert(peer_id, (now_ms + SUGGESTION_TTL_MS, suggestions));
                        self.send_reply(
                            peer_id,
                            &format!("Did you mean: {}? Reply 1-{} or '?'", choices, count),
                        )
                        .await?;
                    } else {
                        self.send_reply(peer_id, &format!("Unknown '{}'. Send '?' for numbered menu.", verb))
                            .await?;
                    }
                    return Ok(());
                };

                let decision = self.auth.authorize_action(
                    peer_id,
                    msg.pki,
                    action.tier,
                    action.capability,
                    action.target.as_deref(),
                    totp.as_deref(),
                    now_ms,
                );
                self.persist_state();

                match decision {
                    AuthDecision::Granted { method } => {
                        self.execute_action(peer_id, action, method).await?;
                    }
                    AuthDecision::NeedsChallenge => {
                        let summary = action.summary.clone();
                        let (nonce, ttl_sec) = self.auth.create_challenge(peer_id, action, now_ms);
                        self.audit(json!({ "outcome": "challenge_issued", "peer": format_node_id_hex(peer_id), "summary": summary }));
                        self.send_reply(
                            peer_id,
                            &format!("Confirm {}? Reply: OK {} <pin> ({}s)", summary, nonce, ttl_sec),
                        )
                        .await?;
                    }
                    AuthDecision::Denied(reason) => {
                        self.audit(json!({ "outcome": "deny", "reason": reason, "peer": format_node_id_hex(peer_id), "verb": verb }));
                        self.send_reply(peer_id, &format!("DENIED: {}", reason)).await?;
                    }
                }
            }
        }
        Ok(())
    }

    async fn execute_action(&self, peer_id: u32, action: ActionPlan, auth_method: &str) -> Result<()> {
        let handler = action.handler_name;
        let summary = action.summary;
        match (action.run)().await {
            Ok(reply) => {
                self.audit(json!({
                    "outcome": "ok",
                    "authMethod": auth_method,
                    "peer": format_node_id_hex(peer_id),
                    "handler": handler,
                    "summary": summary,
                }));
                self.send_reply(peer_id, &reply).await?;
            }
            Err(err) => {
                let msg = err.to_string();
                self.audit(json!({
                    "outcome": "error",
                    "authMethod": auth_method,
                    "peer": format_node_id_hex(peer_id),
                    "handler": handler,
                    "summary": summary,
                    "error": msg,
                }));
                self.send_reply(peer_id, &format!("ERR: {}", msg)).await?;
            }
        }
        Ok(())
    }

    pub async fn poll_once(&mut self, now_ms: u64) -> Result<usize> {
        self.reload_security_if_changed();
        let state = self.radio.fetch_state().await?;
        let max_seq = state
            .messages
            .iter()
            .map(|m| m.seq_id)
            .max()
            .unwrap_or(self.last_seq_id)
            .max(self.last_seq_id);

        if !self.seeded {
            self.last_seq_id = max_seq;
            self.seeded = true;
            self.persist_state();
            return Ok(0);
        }

        let mut fresh: Vec<MeshMessage> = state
            .messages
            .into_iter()
            .filter(|m| m.seq_id > self.last_seq_id)
            .collect();
        fresh.sort_by_key(|m| m.seq_id);

        let mut count = 0;
        for msg in &fresh {
            self.last_seq_id = self.last_seq_id.max(msg.seq_id);
            self.persist_state();
            self.process_message(msg, now_ms).await?;
            count += 1;
        }
        Ok(count)
    }

    pub fn poll_interval_ms(&self) -> u64 {
        self.config.radio.poll_interval_ms
    }
}
