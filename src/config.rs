use anyhow::{Context, Result};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use zeroize::{Zeroize, ZeroizeOnDrop};

pub const OMARCHY_CAPABILITIES: &[&str] = &[
    "omarchy:read",
    "omarchy:lock",
    "omarchy:notify",
    "omarchy:theme",
    "omarchy:controls",
    "omarchy:power",
    "tasks:list",
    "tasks:run",
];

pub const MODC_CAPABILITIES: &[&str] = &[
    "modc:read",
    "modc:apps",
    "modc:vms",
    "modc:backups",
    "modc:theme",
    "modc:assistant",
];

pub const ALL_CAPABILITIES: &[&str] = &[
    "omarchy:read",
    "omarchy:lock",
    "omarchy:notify",
    "omarchy:theme",
    "omarchy:controls",
    "omarchy:power",
    "tasks:list",
    "tasks:run",
    "modc:read",
    "modc:apps",
    "modc:vms",
    "modc:backups",
    "modc:theme",
    "modc:assistant",
];

pub fn home_dir() -> PathBuf {
    std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."))
}

pub fn expand_home(raw: &str) -> PathBuf {
    if raw == "~" {
        return home_dir();
    }
    if let Some(rest) = raw.strip_prefix("~/") {
        return home_dir().join(rest);
    }
    PathBuf::from(raw)
}

pub fn default_config_path() -> PathBuf {
    if let Ok(p) = std::env::var("OMARCHY_BRIDGE_CONFIG") {
        if !p.trim().is_empty() {
            return expand_home(&p);
        }
    }
    home_dir()
        .join(".config")
        .join("omarchy-mesh-bridge")
        .join("config.json")
}

pub fn default_tasks_path() -> PathBuf {
    home_dir()
        .join(".config")
        .join("omarchy-mesh-bridge")
        .join("tasks.json")
}

pub fn default_state_path() -> PathBuf {
    home_dir()
        .join(".local")
        .join("state")
        .join("omarchy-mesh-bridge")
        .join("state.json")
}

pub fn default_audit_path() -> PathBuf {
    home_dir()
        .join(".local")
        .join("state")
        .join("omarchy-mesh-bridge")
        .join("audit.jsonl")
}

/// Parse an Off-Grid OS / Meshtastic node ID from "!20edcf8f", "0x20edcf8f", or uint32 decimal.
pub fn parse_node_id(raw: &str) -> Option<u32> {
    let s = raw.trim();
    if let Some(hex) = s.strip_prefix('!') {
        if !hex.is_empty() && hex.len() <= 8 {
            return u32::from_str_radix(hex, 16).ok().filter(|&v| v > 0);
        }
        return None;
    }
    if let Some(hex) = s.strip_prefix("0x").or_else(|| s.strip_prefix("0X")) {
        if !hex.is_empty() && hex.len() <= 8 {
            return u32::from_str_radix(hex, 16).ok().filter(|&v| v > 0);
        }
        return None;
    }
    s.parse::<u32>().ok().filter(|&v| v > 0)
}

pub fn format_node_id_hex(id: u32) -> String {
    format!("!{:08x}", id)
}

pub fn is_safe_profile_id(id: &str) -> bool {
    !id.is_empty()
        && id.len() <= 32
        && id.as_bytes()[0].is_ascii_alphanumeric()
        && id
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || matches!(b, b'-' | b'_'))
}

pub fn is_safe_task_name(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 48
        && name.as_bytes()[0].is_ascii_alphanumeric()
        && name
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || matches!(b, b'.' | b'_' | b'-'))
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "lowercase")]
pub enum PeerRole {
    #[default]
    Owner,
    Readonly,
}

/// Per-device LoRa authentication policy:
/// - `PkiTrusted`: PKI-encrypted DMs run reads & routine writes with zero OTP; high-privilege actions step up.
/// - `Session`: `sudo`-style timed window — authenticate once with TOTP, then run routine cmds freely until TTL or `logout`.
/// - `Totp`: Require a fresh 6-digit TOTP (or PIN challenge) on every command.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "kebab-case")]
pub enum AuthMode {
    PkiTrusted,
    Session,
    #[default]
    Totp,
}

impl AuthMode {
    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_ascii_lowercase().as_str() {
            "pki-trusted" | "pki" | "trusted" => Some(Self::PkiTrusted),
            "session" | "timed" | "timed-session" => Some(Self::Session),
            "totp" | "strict" | "every-command" => Some(Self::Totp),
            _ => None,
        }
    }

    pub fn as_str(&self) -> &'static str {
        match self {
            Self::PkiTrusted => "pki-trusted",
            Self::Session => "session",
            Self::Totp => "totp",
        }
    }
}

/// Capabilities that always require fresh step-up verification (TOTP or challenge+PIN),
/// even when a device is in `pki-trusted` mode or inside an active timed `session`.
pub fn is_high_privilege_capability(capability: &str) -> bool {
    matches!(
        capability,
        "omarchy:power" | "modc:vms" | "modc:backups" | "modc:assistant"
    )
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProfileConfig {
    #[serde(default)]
    pub label: String,
    #[serde(default)]
    pub description: String,
    #[serde(default)]
    pub capabilities: Vec<String>,
    #[serde(default)]
    pub allowed_modc_apps: Vec<String>,
    #[serde(default)]
    pub allowed_modc_vms: Vec<String>,
    #[serde(default)]
    pub allowed_tasks: Vec<String>,
}

impl ProfileConfig {
    fn list_allows(list: &[String], target: &str) -> bool {
        list.iter()
            .any(|item| item == "*" || item.eq_ignore_ascii_case(target))
    }

    pub fn allows(&self, capability: &str, target: Option<&str>) -> bool {
        if capability == "core:help" {
            return true;
        }
        let cap_ok = self
            .capabilities
            .iter()
            .any(|c| c == "*" || c == capability);
        if !cap_ok {
            return false;
        }
        if let Some(t) = target {
            match capability {
                "modc:apps" => return Self::list_allows(&self.allowed_modc_apps, t),
                "modc:vms" => return Self::list_allows(&self.allowed_modc_vms, t),
                "tasks:run" => return Self::list_allows(&self.allowed_tasks, t),
                _ => {}
            }
        }
        true
    }
}

pub fn default_profiles() -> BTreeMap<String, ProfileConfig> {
    let mut map = BTreeMap::new();
    map.insert(
        "home-admin".into(),
        ProfileConfig {
            label: "Home Admin".into(),
            description: "Full control over Omarchy desktop controls, allowlisted apps/tasks, and MODC services.".into(),
            capabilities: ALL_CAPABILITIES.iter().map(|s| (*s).to_string()).collect(),
            allowed_modc_apps: vec!["*".into()],
            allowed_modc_vms: vec!["*".into()],
            allowed_tasks: vec!["*".into()],
        },
    );
    map.insert(
        "travel-gobag".into(),
        ProfileConfig {
            label: "Travel / Go-Bag".into(),
            description: "Safe field profile: read status, lock/notify/controls on Omarchy, and selected low-risk tasks only.".into(),
            capabilities: vec![
                "omarchy:read".into(),
                "omarchy:lock".into(),
                "omarchy:notify".into(),
                "omarchy:controls".into(),
                "tasks:list".into(),
                "tasks:run".into(),
                "modc:read".into(),
            ],
            allowed_modc_apps: Vec::new(),
            allowed_modc_vms: Vec::new(),
            allowed_tasks: vec!["uptime".into(), "disk-free".into()],
        },
    );
    map.insert(
        "observer".into(),
        ProfileConfig {
            label: "Read-Only Observer".into(),
            description: "Host session, battery, theme, and MODC telemetry only — zero write actions.".into(),
            capabilities: vec![
                "omarchy:read".into(),
                "tasks:list".into(),
                "modc:read".into(),
            ],
            allowed_modc_apps: Vec::new(),
            allowed_modc_vms: Vec::new(),
            allowed_tasks: Vec::new(),
        },
    );
    map
}

#[derive(Debug, Clone, Serialize, Deserialize, Zeroize, ZeroizeOnDrop)]
#[serde(rename_all = "camelCase")]
pub struct PeerEntry {
    #[zeroize(skip)]
    pub node_id: u32,
    #[serde(default)]
    #[zeroize(skip)]
    pub node_id_hex: String,
    #[serde(default)]
    #[zeroize(skip)]
    pub label: String,
    #[serde(default)]
    #[zeroize(skip)]
    pub role: PeerRole,
    #[serde(default)]
    #[zeroize(skip)]
    pub profile: String,
    #[serde(default)]
    pub totp_secret: String,
    #[serde(default)]
    #[zeroize(skip)]
    pub require_pki: bool,
    #[serde(default)]
    #[zeroize(skip)]
    pub auth_mode: AuthMode,
    #[serde(default)]
    #[zeroize(skip)]
    pub paired_at: Option<String>,
}

impl PeerEntry {
    pub fn effective_profile_id(&self) -> &str {
        let p = self.profile.trim();
        if !p.is_empty() {
            return p;
        }
        match self.role {
            PeerRole::Owner => "home-admin",
            PeerRole::Readonly => "observer",
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Zeroize, ZeroizeOnDrop)]
#[serde(rename_all = "camelCase")]
pub struct RadioConfig {
    #[serde(default = "default_adapter")]
    #[zeroize(skip)]
    pub adapter: String,
    #[serde(default = "default_radio_url")]
    #[zeroize(skip)]
    pub base_url: String,
    #[serde(default)]
    pub api_pin: String,
    #[serde(default = "default_poll_ms")]
    #[zeroize(skip)]
    pub poll_interval_ms: u64,
    #[serde(default = "default_max_bytes")]
    #[zeroize(skip)]
    pub max_reply_bytes: usize,
    #[serde(default = "default_max_chunks")]
    #[zeroize(skip)]
    pub max_reply_chunks: usize,
}

impl Default for RadioConfig {
    fn default() -> Self {
        Self {
            adapter: default_adapter(),
            base_url: default_radio_url(),
            api_pin: String::new(),
            poll_interval_ms: default_poll_ms(),
            max_reply_bytes: default_max_bytes(),
            max_reply_chunks: default_max_chunks(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Zeroize, ZeroizeOnDrop)]
#[serde(rename_all = "camelCase")]
pub struct SecurityConfig {
    #[serde(default = "default_true")]
    #[zeroize(skip)]
    pub require_dm: bool,
    #[serde(default)]
    #[zeroize(skip)]
    pub require_pki_when_available: bool,
    #[serde(default)]
    pub allowed_peers: Vec<PeerEntry>,
    #[serde(default)]
    pub totp_secret: String,
    #[serde(default)]
    pub pin: String,
    #[serde(default = "default_true")]
    #[zeroize(skip)]
    pub require_totp_for_reads: bool,
    #[serde(default = "default_challenge_ttl")]
    #[zeroize(skip)]
    pub challenge_ttl_sec: u64,
    /// Timed unlock window for devices using `AuthMode::Session` (default 30 min).
    #[serde(default = "default_session_ttl")]
    #[zeroize(skip)]
    pub session_ttl_sec: u64,
    #[serde(default = "default_max_failures")]
    #[zeroize(skip)]
    pub max_failed_attempts: u32,
    #[serde(default = "default_lockout_sec")]
    #[zeroize(skip)]
    pub lockout_sec: u64,
    /// Host-level override mode: "normal", "paused", or "profile:<profile-id>" (ceiling intersection).
    #[serde(default = "default_host_mode")]
    #[zeroize(skip)]
    pub host_mode: String,
    /// Reusable capability/skill profiles assigned to paired devices or host ceiling mode.
    #[serde(default)]
    #[zeroize(skip)]
    pub profiles: BTreeMap<String, ProfileConfig>,
}

impl Default for SecurityConfig {
    fn default() -> Self {
        Self {
            require_dm: true,
            require_pki_when_available: false,
            allowed_peers: Vec::new(),
            totp_secret: String::new(),
            pin: String::new(),
            require_totp_for_reads: true,
            challenge_ttl_sec: default_challenge_ttl(),
            session_ttl_sec: default_session_ttl(),
            max_failed_attempts: default_max_failures(),
            lockout_sec: default_lockout_sec(),
            host_mode: default_host_mode(),
            profiles: default_profiles(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Zeroize, ZeroizeOnDrop)]
#[serde(rename_all = "camelCase")]
pub struct ModcConfig {
    #[serde(default = "default_true")]
    #[zeroize(skip)]
    pub enabled: bool,
    #[serde(default = "default_modc_url")]
    #[zeroize(skip)]
    pub base_url: String,
    #[serde(default)]
    pub device_token: String,
    #[serde(default)]
    pub access_token: String,
}

impl Default for ModcConfig {
    fn default() -> Self {
        Self {
            enabled: true,
            base_url: default_modc_url(),
            device_token: String::new(),
            access_token: String::new(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OmarchyConfig {
    #[serde(default = "default_true")]
    pub enabled: bool,
    #[serde(default = "default_tasks_str")]
    pub tasks_file: String,
    #[serde(default = "default_true")]
    pub allow_lock: bool,
    #[serde(default = "default_true")]
    pub allow_notify: bool,
    #[serde(default = "default_true")]
    pub allow_theme: bool,
    #[serde(default = "default_true")]
    pub allow_controls: bool,
    /// High-privilege host power control (sleep / reboot / shutdown) — opt-in, false by default.
    #[serde(default)]
    pub allow_power: bool,
}

impl Default for OmarchyConfig {
    fn default() -> Self {
        Self {
            enabled: true,
            tasks_file: default_tasks_str(),
            allow_lock: true,
            allow_notify: true,
            allow_theme: true,
            allow_controls: true,
            allow_power: false,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Config {
    #[serde(default)]
    pub radio: RadioConfig,
    #[serde(default)]
    pub security: SecurityConfig,
    #[serde(default)]
    pub modc: ModcConfig,
    #[serde(default)]
    pub omarchy: OmarchyConfig,
    #[serde(default = "default_state_str")]
    pub state_file: String,
    #[serde(default = "default_audit_str")]
    pub audit_log_file: String,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            radio: RadioConfig::default(),
            security: SecurityConfig::default(),
            modc: ModcConfig::default(),
            omarchy: OmarchyConfig::default(),
            state_file: default_state_str(),
            audit_log_file: default_audit_str(),
        }
    }
}

impl Config {
    pub fn normalize(mut self) -> Self {
        self.radio.base_url = self.radio.base_url.trim_end_matches('/').to_string();
        self.radio.poll_interval_ms = self.radio.poll_interval_ms.max(500);
        self.radio.max_reply_bytes = self.radio.max_reply_bytes.clamp(80, 180);
        self.radio.max_reply_chunks = self.radio.max_reply_chunks.clamp(1, 3);
        self.security.challenge_ttl_sec = self.security.challenge_ttl_sec.clamp(30, 300);
        self.security.session_ttl_sec = self.security.session_ttl_sec.clamp(60, 86_400);
        self.security.max_failed_attempts = self.security.max_failed_attempts.max(3);
        self.security.lockout_sec = self.security.lockout_sec.max(60);
        if self.security.host_mode.trim().is_empty() {
            self.security.host_mode = default_host_mode();
        }
        if self.security.profiles.is_empty() {
            self.security.profiles = default_profiles();
        }
        if self.omarchy.tasks_file.trim().is_empty() {
            self.omarchy.tasks_file = default_tasks_str();
        }
        if self.state_file.trim().is_empty() {
            self.state_file = default_state_str();
        }
        if self.audit_log_file.trim().is_empty() {
            self.audit_log_file = default_audit_str();
        }
        self.modc.base_url = self.modc.base_url.trim_end_matches('/').to_string();
        for p in &mut self.security.allowed_peers {
            if p.node_id_hex.is_empty() {
                p.node_id_hex = format_node_id_hex(p.node_id);
            }
            if p.label.is_empty() {
                p.label = p.node_id_hex.clone();
            }
        }
        self
    }

    pub fn resolved_tasks_file(&self) -> PathBuf {
        expand_home(&self.omarchy.tasks_file)
    }
    pub fn resolved_state_file(&self) -> PathBuf {
        expand_home(&self.state_file)
    }
    pub fn resolved_audit_file(&self) -> PathBuf {
        expand_home(&self.audit_log_file)
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct TaskEntry {
    #[serde(default)]
    pub description: String,
    /// "exec" (fixed argv array, zero shell) or "desktop-app" (XDG desktop ID launched on Hyprland/Wayland).
    #[serde(default = "default_task_kind")]
    pub kind: String,
    #[serde(default = "default_task_tier")]
    pub tier: String,
    #[serde(default)]
    pub exec: Vec<String>,
    #[serde(default)]
    pub desktop_id: Option<String>,
    #[serde(default = "default_task_timeout")]
    pub timeout_ms: u64,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TasksFile {
    #[serde(default)]
    pub tasks: BTreeMap<String, TaskEntry>,
}

pub fn load_tasks_file(path: &Path) -> TasksFile {
    let Ok(raw) = fs::read_to_string(path) else {
        return TasksFile::default();
    };
    serde_json::from_str::<TasksFile>(&raw).unwrap_or_default()
}

pub fn save_tasks_file(path: &Path, tasks: &TasksFile) -> Result<()> {
    save_secure_json(path, tasks)
}

pub fn load_config(path: &Path) -> Result<Config> {
    let raw = fs::read_to_string(path)
        .with_context(|| format!("Config not found at {}. Run: omarchy-mesh-bridge init", path.display()))?;
    let cfg: Config = serde_json::from_str(&raw).context("Invalid config JSON")?;
    Ok(cfg.normalize())
}

pub fn load_or_default_config(path: &Path) -> Config {
    load_config(path).unwrap_or_else(|_| Config::default().normalize())
}

pub fn save_secure_json<T: Serialize>(path: &Path, value: &T) -> Result<()> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
        let _ = fs::set_permissions(parent, fs::Permissions::from_mode(0o700));
    }
    let tmp = path.with_extension("tmp");
    let json = serde_json::to_string_pretty(value)? + "\n";
    let mut f = OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(true)
        .mode(0o600)
        .open(&tmp)?;
    f.write_all(json.as_bytes())?;
    f.sync_all()?;
    drop(f);
    fs::set_permissions(&tmp, fs::Permissions::from_mode(0o600))?;
    fs::rename(&tmp, path)?;
    Ok(())
}

fn default_adapter() -> String { "offgrid-http".to_string() }
fn default_radio_url() -> String { "http://192.168.1.154".to_string() }
fn default_modc_url() -> String { "http://127.0.0.1:2021".to_string() }
fn default_poll_ms() -> u64 { 1500 }
fn default_max_bytes() -> usize { 154 }
fn default_max_chunks() -> usize { 2 }
fn default_true() -> bool { true }
fn default_challenge_ttl() -> u64 { 90 }
fn default_session_ttl() -> u64 { 1800 }
fn default_max_failures() -> u32 { 5 }
fn default_lockout_sec() -> u64 { 900 }
fn default_host_mode() -> String { "normal".to_string() }
fn default_task_kind() -> String { "exec".to_string() }
fn default_task_tier() -> String { "write".to_string() }
fn default_task_timeout() -> u64 { 10_000 }
fn default_tasks_str() -> String { default_tasks_path().to_string_lossy().into_owned() }
fn default_state_str() -> String { default_state_path().to_string_lossy().into_owned() }
fn default_audit_str() -> String { default_audit_path().to_string_lossy().into_owned() }

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn default_and_normalize_populate_state_and_audit_paths() {
        let cfg = Config::default().normalize();
        assert!(!cfg.state_file.is_empty());
        assert!(!cfg.audit_log_file.is_empty());
        assert!(!cfg.omarchy.tasks_file.is_empty());

        let mut blank = cfg.clone();
        blank.state_file.clear();
        blank.audit_log_file.clear();
        blank.omarchy.tasks_file.clear();
        let healed = blank.normalize();
        assert!(!healed.state_file.is_empty());
        assert!(!healed.audit_log_file.is_empty());
        assert!(!healed.omarchy.tasks_file.is_empty());
    }
}
