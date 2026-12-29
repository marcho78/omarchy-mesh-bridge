use anyhow::{Context, Result};
use serde::{Deserialize, Serialize};
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use zeroize::{Zeroize, ZeroizeOnDrop};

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

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "lowercase")]
pub enum PeerRole {
    #[default]
    Owner,
    Readonly,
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
    pub totp_secret: String,
    #[serde(default)]
    #[zeroize(skip)]
    pub require_pki: bool,
    #[serde(default)]
    #[zeroize(skip)]
    pub paired_at: Option<String>,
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
    #[serde(default = "default_max_failures")]
    #[zeroize(skip)]
    pub max_failed_attempts: u32,
    #[serde(default = "default_lockout_sec")]
    #[zeroize(skip)]
    pub lockout_sec: u64,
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
            max_failed_attempts: default_max_failures(),
            lockout_sec: default_lockout_sec(),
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
}

impl Default for OmarchyConfig {
    fn default() -> Self {
        Self {
            enabled: true,
            tasks_file: default_tasks_str(),
            allow_lock: true,
            allow_notify: true,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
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

impl Config {
    pub fn normalize(mut self) -> Self {
        self.radio.base_url = self.radio.base_url.trim_end_matches('/').to_string();
        self.radio.poll_interval_ms = self.radio.poll_interval_ms.max(500);
        self.radio.max_reply_bytes = self.radio.max_reply_bytes.clamp(80, 180);
        self.radio.max_reply_chunks = self.radio.max_reply_chunks.clamp(1, 3);
        self.security.challenge_ttl_sec = self.security.challenge_ttl_sec.clamp(30, 300);
        self.security.max_failed_attempts = self.security.max_failed_attempts.max(3);
        self.security.lockout_sec = self.security.lockout_sec.max(60);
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

pub fn load_config(path: &Path) -> Result<Config> {
    let raw = fs::read_to_string(path)
        .with_context(|| format!("Config not found at {}. Run: omarchy-mesh-bridge init", path.display()))?;
    let cfg: Config = serde_json::from_str(&raw).context("Invalid config JSON")?;
    Ok(cfg.normalize())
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
fn default_max_failures() -> u32 { 5 }
fn default_lockout_sec() -> u64 { 900 }
fn default_tasks_str() -> String { default_tasks_path().to_string_lossy().into_owned() }
fn default_state_str() -> String { default_state_path().to_string_lossy().into_owned() }
fn default_audit_str() -> String { default_audit_path().to_string_lossy().into_owned() }
