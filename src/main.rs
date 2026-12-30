use anyhow::{bail, Context, Result};
use clap::{Parser, Subcommand, ValueEnum};
use omarchy_mesh_bridge::apps::{discover_desktop_apps, is_safe_desktop_id};
use omarchy_mesh_bridge::config::{
    default_config_path, default_tasks_path, format_node_id_hex, is_safe_profile_id,
    is_safe_task_name, load_config, load_or_default_config, load_tasks_file, parse_node_id,
    save_secure_json, save_tasks_file, AuthMode, Config, PeerEntry, PeerRole, ProfileConfig,
    TaskEntry, ALL_CAPABILITIES, MODC_CAPABILITIES, OMARCHY_CAPABILITIES,
};
use omarchy_mesh_bridge::daemon::{system_now_ms, BridgeDaemon};
use omarchy_mesh_bridge::handlers::{modc::ModcHandler, omarchy::OmarchyHandler, Handler};
use omarchy_mesh_bridge::modc_client::ModcClient;
use omarchy_mesh_bridge::pairing::{commit_paired_peer, revoke_paired_peer, PairInspect, PairingSession};
use omarchy_mesh_bridge::radio::offgrid_http::OffGridHttpAdapter;
use omarchy_mesh_bridge::radio::RadioAdapter;
use omarchy_mesh_bridge::totp::{build_totp_uri, generate_totp_secret, render_terminal_qr, totp_code};
use serde_json::{json, Value};
use std::fs;
use std::io::{self, BufRead, Write};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Command as StdCommand;
use std::sync::{Arc, RwLock};
use std::time::Duration;

#[derive(Parser)]
#[command(
    name = "omarchy-mesh-bridge",
    version,
    about = "Zero-trust Off-Grid LoRa bridge for My Own Data Center (MODC) & Omarchy"
)]
struct Cli {
    /// Custom path to config.json (defaults to ~/.config/omarchy-mesh-bridge/config.json)
    #[arg(long, global = true)]
    config: Option<PathBuf>,

    #[command(subcommand)]
    command: Commands,
}

#[derive(Copy, Clone, ValueEnum)]
enum CliRole {
    Owner,
    Readonly,
}

#[derive(Subcommand)]
enum ProfileSubcommand {
    /// List all configured capability profiles
    List {
        #[arg(long)]
        json: bool,
    },
    /// Create or update a profile from JSON payload
    Upsert {
        #[arg(long)]
        id: String,
        #[arg(long)]
        payload: String,
        #[arg(long)]
        json: bool,
    },
    /// Delete a profile by ID
    Delete {
        id: String,
        #[arg(long)]
        json: bool,
    },
}

#[derive(Subcommand)]
enum TaskSubcommand {
    /// List allowlisted commands & desktop apps in tasks.json
    List {
        #[arg(long)]
        json: bool,
    },
    /// Add or update a shell-free argv command task
    AddCommand {
        #[arg(long)]
        name: String,
        #[arg(long, default_value = "write")]
        tier: String,
        #[arg(long, default_value = "")]
        description: String,
        #[arg(long, default_value_t = 10_000)]
        timeout_ms: u64,
        /// JSON string array of argv tokens, e.g. '["uptime","-p"]'
        #[arg(long)]
        exec_json: Option<String>,
        #[arg(last = true)]
        argv: Vec<String>,
        #[arg(long)]
        json: bool,
    },
    /// Add or update an installed desktop application task
    AddApp {
        #[arg(long)]
        name: String,
        #[arg(long)]
        desktop_id: String,
        #[arg(long, default_value = "write")]
        tier: String,
        #[arg(long, default_value = "")]
        description: String,
        #[arg(long)]
        json: bool,
    },
    /// Remove a task from tasks.json
    Remove {
        name: String,
        #[arg(long)]
        json: bool,
    },
}

#[derive(Subcommand)]
enum Commands {
    /// Interactive setup wizard (creates chmod 0600 config.json)
    Init {
        /// Create default config.json and tasks.json without prompting (safe for GUI first run)
        #[arg(long)]
        defaults: bool,
    },
    /// Show bridge status, host mode, daemon state, and summary counts
    Status {
        #[arg(long)]
        json: bool,
        /// Also probe home Off-Grid OS radio & local MODC connectivity
        #[arg(long)]
        live: bool,
    },
    /// View or switch active host mode ("normal", "paused", or "profile:<id>")
    Mode {
        /// Optional new mode to set (omit to read current mode)
        value: Option<String>,
        #[arg(long)]
        json: bool,
    },
    /// Manage capability/skill profiles
    Profiles {
        #[command(subcommand)]
        action: ProfileSubcommand,
    },
    /// Manage allowlisted commands and installed desktop applications (tasks.json)
    Tasks {
        #[command(subcommand)]
        action: TaskSubcommand,
    },
    /// List installed XDG desktop applications available to allowlist
    DesktopApps {
        #[arg(long)]
        json: bool,
    },
    /// Show recent audit log events
    Audit {
        #[arg(long, default_value_t = 40)]
        limit: usize,
        #[arg(long)]
        json: bool,
    },
    /// View or update bridge connection & security settings
    Settings {
        #[arg(long)]
        json: bool,
        #[arg(long)]
        radio_url: Option<String>,
        #[arg(long)]
        modc_url: Option<String>,
        #[arg(long)]
        poll_ms: Option<u64>,
        #[arg(long)]
        modc_enabled: Option<bool>,
        #[arg(long)]
        omarchy_enabled: Option<bool>,
        #[arg(long)]
        omarchy_allow_lock: Option<bool>,
        #[arg(long)]
        omarchy_allow_notify: Option<bool>,
        #[arg(long)]
        omarchy_allow_theme: Option<bool>,
        #[arg(long)]
        omarchy_allow_controls: Option<bool>,
        #[arg(long)]
        omarchy_allow_power: Option<bool>,
        #[arg(long)]
        require_pki: Option<bool>,
        #[arg(long)]
        require_totp_for_reads: Option<bool>,
        #[arg(long)]
        session_ttl_sec: Option<u64>,
        #[arg(long)]
        pin: Option<String>,
        #[arg(long)]
        clear_pin: bool,
        #[arg(long)]
        device_token: Option<String>,
    },
    /// Open a timed single-use LoRa DM pairing window (generates per-device TOTP locally)
    Pair {
        #[arg(long)]
        label: Option<String>,
        #[arg(long, default_value_t = 120)]
        ttl: u64,
        #[arg(long, value_enum, default_value_t = CliRole::Owner)]
        role: CliRole,
        /// Profile ID to assign to the newly paired radio (e.g. home-admin, travel-gobag, observer)
        #[arg(long)]
        profile: Option<String>,
        #[arg(long)]
        require_pki: bool,
        /// Per-device authentication policy: pki-trusted, session, or totp
        #[arg(long, default_value = "pki-trusted")]
        auth_mode: String,
        /// Emit newline-delimited JSON events and read approve/reject on stdin (for GUI integration)
        #[arg(long)]
        json_stream: bool,
    },
    /// List all paired LoRa devices, roles, and assigned profiles
    Devices {
        #[arg(long)]
        json: bool,
    },
    /// Assign a profile to an already-paired LoRa device
    DeviceProfile {
        node_id: String,
        profile_id: String,
        #[arg(long)]
        json: bool,
    },
    /// Set a paired device's authentication policy ("pki-trusted", "session", or "totp")
    DeviceAuth {
        node_id: String,
        auth_mode: String,
        #[arg(long)]
        require_pki: Option<bool>,
        #[arg(long)]
        json: bool,
    },
    /// Immediately revoke a lost/stolen device by node ID (e.g. !20edcf8f)
    Revoke {
        node_id: String,
        #[arg(long)]
        json: bool,
    },
    /// Print current 6-digit TOTP code for a paired device (or first device)
    Totp {
        node_id: Option<String>,
        #[arg(long)]
        json: bool,
    },
    /// Verify connectivity to your home Off-Grid OS radio & local MODC
    Test {
        #[arg(long)]
        json: bool,
    },
    /// Run the bridge daemon (hot-reloads config changes automatically)
    Run,
}

fn prompt(label: &str) -> Result<String> {
    print!("{}", label);
    io::stdout().flush()?;
    let mut line = String::new();
    io::stdin().read_line(&mut line)?;
    Ok(line.trim().to_string())
}

fn emit_json_line(val: &Value) {
    println!("{}", val);
    let _ = io::stdout().flush();
}

fn ensure_starter_tasks_file(tasks_path: &Path) -> Result<()> {
    if tasks_path.exists() {
        return Ok(());
    }
    if let Some(parent) = tasks_path.parent() {
        fs::create_dir_all(parent)?;
        let _ = fs::set_permissions(parent, fs::Permissions::from_mode(0o700));
    }
    let starter = serde_json::json!({
        "tasks": {
            "uptime": {
                "description": "Show host uptime",
                "kind": "exec",
                "tier": "read",
                "exec": ["uptime", "-p"],
                "timeoutMs": 5000
            },
            "disk-free": {
                "description": "Show root disk usage",
                "kind": "exec",
                "tier": "read",
                "exec": ["df", "-h", "--output=pcent,avail", "/"],
                "timeoutMs": 5000
            },
            "restart-waybar": {
                "description": "Reload Omarchy top bar",
                "kind": "exec",
                "tier": "write",
                "exec": ["omarchy-restart-waybar"],
                "timeoutMs": 10000
            }
        }
    });
    fs::write(tasks_path, serde_json::to_string_pretty(&starter)? + "\n")?;
    let _ = fs::set_permissions(tasks_path, fs::Permissions::from_mode(0o600));
    Ok(())
}

fn is_systemd_service_active() -> bool {
    StdCommand::new("systemctl")
        .args(["--user", "is-active", "--quiet", "omarchy-mesh-bridge.service"])
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

fn cmd_init(cfg_path: &Path, defaults: bool) -> Result<()> {
    let tasks_path = default_tasks_path();
    if defaults {
        if !cfg_path.exists() {
            let cfg = Config::default().normalize();
            save_secure_json(cfg_path, &cfg)?;
        }
        ensure_starter_tasks_file(&tasks_path)?;
        println!("Initialized config at {}", cfg_path.display());
        return Ok(());
    }

    println!("\nOmarchy Mesh Bridge — Guided Setup\n");
    let radio_url = {
        let s = prompt("Home Off-Grid OS radio URL [http://192.168.1.154]: ")?;
        if s.is_empty() { "http://192.168.1.154".into() } else { s }
    };
    let modc_url = {
        let s = prompt("Local MODC omarchyd URL [http://127.0.0.1:2021]: ")?;
        if s.is_empty() { "http://127.0.0.1:2021".into() } else { s }
    };
    let device_token = prompt("MODC deviceToken (leave blank to add later): ")?;
    let pin = prompt("Optional challenge fallback PIN (leave blank for TOTP-only): ")?;
    let peer_raw = prompt("Optional initial node ID to allow now (leave blank to use `pair`): ")?;

    let mut cfg = Config::default().normalize();
    cfg.radio.base_url = radio_url;
    cfg.modc.base_url = modc_url;
    cfg.modc.device_token = device_token;
    cfg.security.pin = pin;

    let mut initial_totp: Option<(String, String)> = None;
    if !peer_raw.is_empty() {
        let Some(node_id) = parse_node_id(&peer_raw) else {
            bail!("Invalid node ID '{}'. Use !20edcf8f, 0x20edcf8f, or decimal.", peer_raw);
        };
        let label = {
            let s = prompt("Device label [My Radio]: ")?;
            if s.is_empty() { "My Radio".into() } else { s }
        };
        let sec = generate_totp_secret();
        let hex = format_node_id_hex(node_id);
        let uri = build_totp_uri(&sec, &format!("{} ({})", label, hex), "OmarchyMeshBridge");
        cfg.security.allowed_peers.push(PeerEntry {
            node_id,
            node_id_hex: hex,
            label,
            role: PeerRole::Owner,
            profile: "home-admin".into(),
            totp_secret: (*sec).clone(),
            require_pki: true,
            auth_mode: AuthMode::PkiTrusted,
            paired_at: Some(chrono::Utc::now().to_rfc3339()),
        });
        initial_totp = Some(((*sec).clone(), uri));
    }

    let cfg = cfg.normalize();
    save_secure_json(cfg_path, &cfg)?;
    ensure_starter_tasks_file(&tasks_path)?;

    println!("\nSaved config (chmod 0600): {}", cfg_path.display());
    println!("Starter tasks file:        {}", tasks_path.display());
    if let Some((sec, uri)) = initial_totp {
        println!("\nPer-device TOTP Secret (NEVER transmitted over LoRa — scan into your authenticator app):");
        println!("  Secret:  {}", sec);
        println!("  URI:     {}\n", uri);
        if let Some(qr) = render_terminal_qr(&uri) {
            println!("{}", qr);
        }
    } else {
        println!("\nNext step — pair your field radio over an encrypted LoRa DM:");
        println!("  omarchy-mesh-bridge pair --label \"My T-Deck Plus\" --profile home-admin\n");
    }
    Ok(())
}

async fn cmd_status(cfg_path: &Path, json_out: bool, live: bool) -> Result<()> {
    let config_exists = cfg_path.exists();
    let cfg = load_or_default_config(cfg_path);
    let tasks = load_tasks_file(&cfg.resolved_tasks_file());
    let daemon_active = is_systemd_service_active();

    let live_info = if live {
        let radio_res = match OffGridHttpAdapter::new(&cfg.radio) {
            Ok(r) => match r.fetch_state().await {
                Ok(st) => json!({
                    "ok": true,
                    "protocol": st.active_protocol,
                    "peers": st.peers.len(),
                    "messages": st.messages.len(),
                }),
                Err(e) => json!({ "ok": false, "error": e.to_string() }),
            },
            Err(e) => json!({ "ok": false, "error": e.to_string() }),
        };
        let modc_res = if cfg.modc.enabled {
            match ModcClient::new(&cfg.modc) {
                Ok(m) => match m.ping().await {
                    Ok(v) => json!({
                        "ok": true,
                        "name": v.get("name").or_else(|| v.get("version")).and_then(Value::as_str).unwrap_or("online"),
                    }),
                    Err(e) => json!({ "ok": false, "error": e.to_string() }),
                },
                Err(e) => json!({ "ok": false, "error": e.to_string() }),
            }
        } else {
            json!({ "ok": false, "disabled": true })
        };
        Some(json!({ "radio": radio_res, "modc": modc_res }))
    } else {
        None
    };

    if json_out {
        let hostname = fs::read_to_string("/etc/hostname")
            .ok()
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| "omarchy".into());
        let profiles_summary: Vec<Value> = cfg
            .security
            .profiles
            .iter()
            .map(|(id, p)| json!({ "id": id, "label": p.label }))
            .collect();
        emit_json_line(&json!({
            "configExists": config_exists,
            "configPath": cfg_path.display().to_string(),
            "hostname": hostname,
            "daemonActive": daemon_active,
            "hostMode": cfg.security.host_mode,
            "radioUrl": cfg.radio.base_url,
            "modcUrl": cfg.modc.base_url,
            "modcEnabled": cfg.modc.enabled,
            "omarchyEnabled": cfg.omarchy.enabled,
            "pollIntervalMs": cfg.radio.poll_interval_ms,
            "peerCount": cfg.security.allowed_peers.len(),
            "profileCount": cfg.security.profiles.len(),
            "taskCount": tasks.tasks.len(),
            "profiles": profiles_summary,
            "live": live_info,
        }));
        return Ok(());
    }

    println!("Daemon:    {}", if daemon_active { "active (systemd --user)" } else { "inactive" });
    println!("Host mode: {}", cfg.security.host_mode);
    println!("Config:    {} ({})", cfg_path.display(), if config_exists { "ok" } else { "defaults" });
    println!("Radio:     {}", cfg.radio.base_url);
    println!("MODC:      {} ({})", cfg.modc.base_url, if cfg.modc.enabled { "enabled" } else { "disabled" });
    println!(
        "Inventory: {} device(s), {} profile(s), {} task(s)",
        cfg.security.allowed_peers.len(),
        cfg.security.profiles.len(),
        tasks.tasks.len()
    );
    Ok(())
}

fn cmd_mode(cfg_path: &Path, value: Option<String>, json_out: bool) -> Result<()> {
    let mut cfg = load_or_default_config(cfg_path);
    if let Some(raw) = value {
        let trimmed = raw.trim().to_string();
        let valid = trimmed == "normal"
            || trimmed == "paused"
            || trimmed
                .strip_prefix("profile:")
                .is_some_and(|pid| cfg.security.profiles.contains_key(pid));
        if !valid {
            bail!(
                "Invalid host mode '{}'. Use 'normal', 'paused', or 'profile:<existing-profile-id>'.",
                trimmed
            );
        }
        cfg.security.host_mode = trimmed;
        save_secure_json(cfg_path, &cfg)?;
    }
    if json_out {
        emit_json_line(&json!({ "ok": true, "hostMode": cfg.security.host_mode }));
    } else {
        println!("Host mode: {}", cfg.security.host_mode);
    }
    Ok(())
}

fn cmd_profiles(cfg_path: &Path, action: ProfileSubcommand) -> Result<()> {
    match action {
        ProfileSubcommand::List { json: json_out } => {
            let cfg = load_or_default_config(cfg_path);
            if json_out {
                emit_json_line(&json!({
                    "hostMode": cfg.security.host_mode,
                    "allCapabilities": ALL_CAPABILITIES,
                    "omarchyCapabilities": OMARCHY_CAPABILITIES,
                    "modcCapabilities": MODC_CAPABILITIES,
                    "profiles": cfg.security.profiles,
                }));
            } else {
                println!("Capability profiles (active host mode: {}):\n", cfg.security.host_mode);
                for (id, p) in &cfg.security.profiles {
                    println!(
                        "  {:16}  {}  caps=[{}]  tasks=[{}]",
                        id,
                        p.label,
                        p.capabilities.join(","),
                        p.allowed_tasks.join(",")
                    );
                }
            }
        }
        ProfileSubcommand::Upsert { id, payload, json: json_out } => {
            let id = id.trim().to_ascii_lowercase();
            if !is_safe_profile_id(&id) {
                bail!("Invalid profile ID '{}'. Use lowercase letters, digits, '-' or '_'.", id);
            }
            let mut profile: ProfileConfig =
                serde_json::from_str(&payload).context("Invalid profile JSON payload")?;
            if profile.label.trim().is_empty() {
                profile.label = id.clone();
            }
            let mut cfg = load_or_default_config(cfg_path);
            cfg.security.profiles.insert(id.clone(), profile.clone());
            save_secure_json(cfg_path, &cfg)?;
            if json_out {
                emit_json_line(&json!({ "ok": true, "id": id, "profile": profile }));
            } else {
                println!("Saved profile '{}' ({}).", id, profile.label);
            }
        }
        ProfileSubcommand::Delete { id, json: json_out } => {
            let mut cfg = load_or_default_config(cfg_path);
            if cfg.security.profiles.len() <= 1 {
                bail!("Cannot delete the last remaining profile.");
            }
            if !cfg.security.profiles.contains_key(&id) {
                bail!("Profile '{}' not found.", id);
            }
            let in_use = cfg
                .security
                .allowed_peers
                .iter()
                .any(|p| p.effective_profile_id() == id);
            if in_use {
                bail!("Profile '{}' is still assigned to a paired device. Reassign the device first.", id);
            }
            cfg.security.profiles.remove(&id);
            if cfg.security.host_mode == format!("profile:{}", id) {
                cfg.security.host_mode = "normal".into();
            }
            save_secure_json(cfg_path, &cfg)?;
            if json_out {
                emit_json_line(&json!({ "ok": true, "deleted": id, "hostMode": cfg.security.host_mode }));
            } else {
                println!("Deleted profile '{}'.", id);
            }
        }
    }
    Ok(())
}

fn cmd_tasks(cfg_path: &Path, action: TaskSubcommand) -> Result<()> {
    let cfg = load_or_default_config(cfg_path);
    let tasks_path = cfg.resolved_tasks_file();
    match action {
        TaskSubcommand::List { json: json_out } => {
            let file = load_tasks_file(&tasks_path);
            if json_out {
                emit_json_line(&json!({
                    "tasksFile": tasks_path.display().to_string(),
                    "tasks": file.tasks,
                }));
            } else {
                println!("Allowlisted tasks ({}):\n", tasks_path.display());
                if file.tasks.is_empty() {
                    println!("  (none registered)");
                }
                for (name, t) in &file.tasks {
                    let detail = if t.kind == "desktop-app" {
                        format!("app:{}", t.desktop_id.as_deref().unwrap_or("?"))
                    } else {
                        t.exec.join(" ")
                    };
                    println!("  {:20}  [{:11}]  tier={:5}  {}", name, t.kind, t.tier, detail);
                }
            }
        }
        TaskSubcommand::AddCommand {
            name,
            tier,
            description,
            timeout_ms,
            exec_json,
            argv,
            json: json_out,
        } => {
            let clean = name.trim().to_ascii_lowercase();
            if !is_safe_task_name(&clean) {
                bail!("Invalid task name '{}'. Use lowercase letters, digits, '.', '_' or '-'.", name);
            }
            let exec: Vec<String> = if let Some(raw_json) = exec_json {
                serde_json::from_str(&raw_json).context("Invalid --exec-json array")?
            } else {
                argv
            };
            if exec.is_empty() || exec[0].trim().is_empty() {
                bail!("Command argv cannot be empty.");
            }
            let norm_tier = if tier.eq_ignore_ascii_case("read") { "read" } else { "write" };
            let entry = TaskEntry {
                description: description.trim().to_string(),
                kind: "exec".into(),
                tier: norm_tier.into(),
                exec,
                desktop_id: None,
                timeout_ms: timeout_ms.clamp(1000, 30_000),
            };
            let mut file = load_tasks_file(&tasks_path);
            file.tasks.insert(clean.clone(), entry.clone());
            save_tasks_file(&tasks_path, &file)?;
            if json_out {
                emit_json_line(&json!({ "ok": true, "name": clean, "task": entry }));
            } else {
                println!("Saved command task '{}' to {}.", clean, tasks_path.display());
            }
        }
        TaskSubcommand::AddApp {
            name,
            desktop_id,
            tier,
            description,
            json: json_out,
        } => {
            let clean = name.trim().to_ascii_lowercase();
            if !is_safe_task_name(&clean) {
                bail!("Invalid task alias '{}'. Use lowercase letters, digits, '.', '_' or '-'.", name);
            }
            let desktop_id = desktop_id.trim().to_string();
            if !is_safe_desktop_id(&desktop_id) {
                bail!("Invalid desktop application ID '{}'.", desktop_id);
            }
            let norm_tier = if tier.eq_ignore_ascii_case("read") { "read" } else { "write" };
            let desc = if description.trim().is_empty() {
                format!("Launch desktop app {}", desktop_id)
            } else {
                description.trim().to_string()
            };
            let entry = TaskEntry {
                description: desc,
                kind: "desktop-app".into(),
                tier: norm_tier.into(),
                exec: Vec::new(),
                desktop_id: Some(desktop_id),
                timeout_ms: 8_000,
            };
            let mut file = load_tasks_file(&tasks_path);
            file.tasks.insert(clean.clone(), entry.clone());
            save_tasks_file(&tasks_path, &file)?;
            if json_out {
                emit_json_line(&json!({ "ok": true, "name": clean, "task": entry }));
            } else {
                println!("Saved desktop app task '{}' to {}.", clean, tasks_path.display());
            }
        }
        TaskSubcommand::Remove { name, json: json_out } => {
            let clean = name.trim().to_ascii_lowercase();
            let mut file = load_tasks_file(&tasks_path);
            if file.tasks.remove(&clean).is_none() {
                bail!("Task '{}' not found.", clean);
            }
            save_tasks_file(&tasks_path, &file)?;
            if json_out {
                emit_json_line(&json!({ "ok": true, "removed": clean }));
            } else {
                println!("Removed task '{}'.", clean);
            }
        }
    }
    Ok(())
}

fn cmd_desktop_apps(json_out: bool) -> Result<()> {
    let apps = discover_desktop_apps();
    if json_out {
        emit_json_line(&json!({ "apps": apps }));
    } else {
        for app in apps {
            println!("  {:34}  {}", app.desktop_id, app.name);
        }
    }
    Ok(())
}

fn cmd_audit(cfg_path: &Path, limit: usize, json_out: bool) -> Result<()> {
    let cfg = load_or_default_config(cfg_path);
    let path = cfg.resolved_audit_file();
    let mut entries: Vec<Value> = Vec::new();
    if let Ok(raw) = fs::read_to_string(&path) {
        for line in raw.lines().rev() {
            if entries.len() >= limit.clamp(1, 500) {
                break;
            }
            let trimmed = line.trim();
            if trimmed.is_empty() {
                continue;
            }
            if let Ok(val) = serde_json::from_str::<Value>(trimmed) {
                entries.push(val);
            }
        }
    }
    if json_out {
        emit_json_line(&json!({ "auditFile": path.display().to_string(), "entries": entries }));
    } else if entries.is_empty() {
        println!("No audit entries yet ({}).", path.display());
    } else {
        for e in entries {
            let ts = e.get("ts").and_then(Value::as_str).unwrap_or("-");
            let outcome = e.get("outcome").and_then(Value::as_str).unwrap_or("-");
            let peer = e.get("peer").and_then(Value::as_str).unwrap_or("-");
            let detail = e
                .get("summary")
                .or_else(|| e.get("reason"))
                .or_else(|| e.get("error"))
                .and_then(Value::as_str)
                .unwrap_or("");
            println!("{}  {:10}  {:10}  {}", ts, outcome, peer, detail);
        }
    }
    Ok(())
}

#[allow(clippy::too_many_arguments)]
fn cmd_settings(
    cfg_path: &Path,
    json_out: bool,
    radio_url: Option<String>,
    modc_url: Option<String>,
    poll_ms: Option<u64>,
    modc_enabled: Option<bool>,
    omarchy_enabled: Option<bool>,
    omarchy_allow_lock: Option<bool>,
    omarchy_allow_notify: Option<bool>,
    omarchy_allow_theme: Option<bool>,
    omarchy_allow_controls: Option<bool>,
    omarchy_allow_power: Option<bool>,
    require_pki: Option<bool>,
    require_totp_for_reads: Option<bool>,
    session_ttl_sec: Option<u64>,
    pin: Option<String>,
    clear_pin: bool,
    device_token: Option<String>,
) -> Result<()> {
    let mut cfg = load_or_default_config(cfg_path);
    let mut dirty = false;
    if let Some(u) = radio_url {
        cfg.radio.base_url = u.trim().trim_end_matches('/').to_string();
        dirty = true;
    }
    if let Some(u) = modc_url {
        cfg.modc.base_url = u.trim().trim_end_matches('/').to_string();
        dirty = true;
    }
    if let Some(ms) = poll_ms {
        cfg.radio.poll_interval_ms = ms.max(500);
        dirty = true;
    }
    if let Some(v) = modc_enabled {
        cfg.modc.enabled = v;
        dirty = true;
    }
    if let Some(v) = omarchy_enabled {
        cfg.omarchy.enabled = v;
        dirty = true;
    }
    if let Some(v) = omarchy_allow_lock {
        cfg.omarchy.allow_lock = v;
        dirty = true;
    }
    if let Some(v) = omarchy_allow_notify {
        cfg.omarchy.allow_notify = v;
        dirty = true;
    }
    if let Some(v) = omarchy_allow_theme {
        cfg.omarchy.allow_theme = v;
        dirty = true;
    }
    if let Some(v) = omarchy_allow_controls {
        cfg.omarchy.allow_controls = v;
        dirty = true;
    }
    if let Some(v) = omarchy_allow_power {
        cfg.omarchy.allow_power = v;
        dirty = true;
    }
    if let Some(v) = require_pki {
        cfg.security.require_pki_when_available = v;
        dirty = true;
    }
    if let Some(v) = require_totp_for_reads {
        cfg.security.require_totp_for_reads = v;
        dirty = true;
    }
    if let Some(secs) = session_ttl_sec {
        cfg.security.session_ttl_sec = secs.clamp(60, 86_400);
        dirty = true;
    }
    if clear_pin {
        cfg.security.pin.clear();
        dirty = true;
    } else if let Some(p) = pin {
        cfg.security.pin = p.trim().to_string();
        dirty = true;
    }
    if let Some(tok) = device_token {
        cfg.modc.device_token = tok.trim().to_string();
        dirty = true;
    }

    if dirty {
        cfg = cfg.normalize();
        save_secure_json(cfg_path, &cfg)?;
    }

    let summary = json!({
        "ok": true,
        "radioUrl": cfg.radio.base_url,
        "pollIntervalMs": cfg.radio.poll_interval_ms,
        "modcEnabled": cfg.modc.enabled,
        "modcUrl": cfg.modc.base_url,
        "modcTokenConfigured": !cfg.modc.device_token.is_empty(),
        "omarchyEnabled": cfg.omarchy.enabled,
        "omarchyAllowLock": cfg.omarchy.allow_lock,
        "omarchyAllowNotify": cfg.omarchy.allow_notify,
        "omarchyAllowTheme": cfg.omarchy.allow_theme,
        "omarchyAllowControls": cfg.omarchy.allow_controls,
        "omarchyAllowPower": cfg.omarchy.allow_power,
        "requirePkiWhenAvailable": cfg.security.require_pki_when_available,
        "requireTotpForReads": cfg.security.require_totp_for_reads,
        "sessionTtlSec": cfg.security.session_ttl_sec,
        "pinConfigured": !cfg.security.pin.is_empty(),
        "hostMode": cfg.security.host_mode,
    });
    if json_out {
        emit_json_line(&summary);
    } else {
        println!("{}", serde_json::to_string_pretty(&summary)?);
    }
    Ok(())
}

#[allow(clippy::too_many_arguments)]
async fn cmd_pair(
    cfg_path: &Path,
    label_arg: Option<String>,
    ttl: u64,
    role: CliRole,
    profile_arg: Option<String>,
    require_pki: bool,
    auth_mode_raw: String,
    json_stream: bool,
) -> Result<()> {
    let mut cfg = load_or_default_config(cfg_path);
    let Some(parsed_auth_mode) = AuthMode::parse(&auth_mode_raw) else {
        bail!("Invalid auth mode '{}'. Use 'pki-trusted', 'session', or 'totp'.", auth_mode_raw);
    };
    let role_enum = match role {
        CliRole::Owner => PeerRole::Owner,
        CliRole::Readonly => PeerRole::Readonly,
    };
    let chosen_profile = match profile_arg {
        Some(ref p) if !p.trim().is_empty() => {
            let pid = p.trim().to_string();
            if !cfg.security.profiles.contains_key(&pid) {
                bail!("Profile '{}' not found in config.", pid);
            }
            pid
        }
        _ => match role_enum {
            PeerRole::Owner => "home-admin".into(),
            PeerRole::Readonly => "observer".into(),
        },
    };
    let role_str = match role_enum {
        PeerRole::Owner => "owner",
        PeerRole::Readonly => "readonly",
    };

    let radio = OffGridHttpAdapter::new(&cfg.radio)?;
    let initial = radio.fetch_state().await?;
    let mut last_seq = initial.messages.iter().map(|m| m.seq_id).max().unwrap_or(0);

    let mut session = PairingSession::new(ttl, 3, system_now_ms(), None);

    if json_stream {
        emit_json_line(&json!({
            "event": "started",
            "code": session.code,
            "ttl": session.remaining_sec(system_now_ms()),
            "radioUrl": cfg.radio.base_url,
            "profile": chosen_profile,
        }));
    } else {
        println!("\n╔══════════════════════════════════════════════════════════╗");
        println!("║         Omarchy Mesh Bridge — Secure Device Pair         ║");
        println!("╚══════════════════════════════════════════════════════════╝");
        println!("  Radio:     {}", cfg.radio.base_url);
        println!(
            "  Profile:   {} ({}){}",
            chosen_profile,
            role_str,
            if require_pki { " · PKI required" } else { "" }
        );
        println!("  Window:    {}s (single-use, aborts after 3 bad codes)", session.remaining_sec(system_now_ms()));
        println!("\n  From your T-Deck or phone, send a DIRECT MESSAGE to your home gateway:\n");
        println!("      PAIR {}\n", session.code);
        println!("  Waiting for pairing DM (Ctrl+C to cancel)...");
    }

    let mut matched = None;
    while session.is_open(system_now_ms()) {
        tokio::time::sleep(Duration::from_secs(1)).await;
        let st = match radio.fetch_state().await {
            Ok(s) => s,
            Err(err) => {
                if json_stream {
                    emit_json_line(&json!({ "event": "poll_warning", "error": err.to_string() }));
                } else {
                    eprintln!("  [poll warning] {}", err);
                }
                continue;
            }
        };
        let mut fresh: Vec<_> = st.messages.into_iter().filter(|m| m.seq_id > last_seq).collect();
        fresh.sort_by_key(|m| m.seq_id);

        for msg in fresh {
            last_seq = last_seq.max(msg.seq_id);
            match session.inspect_message(&msg, system_now_ms()) {
                PairInspect::Matched(cand) => {
                    matched = Some(cand);
                    break;
                }
                PairInspect::BadCode { wrong, max } => {
                    if json_stream {
                        emit_json_line(&json!({
                            "event": "bad_code",
                            "peer": format_node_id_hex(msg.peer_node_id),
                            "wrong": wrong,
                            "max": max,
                        }));
                    } else {
                        println!(
                            "  [warn] Rejected invalid pairing code from {} ({}/{})",
                            format_node_id_hex(msg.peer_node_id),
                            wrong,
                            max
                        );
                    }
                }
                PairInspect::AbortedTooManyBadCodes => {
                    if json_stream {
                        emit_json_line(&json!({ "event": "aborted", "reason": "3 invalid pairing codes received" }));
                    }
                    bail!("Pairing ABORTED: 3 invalid pairing codes received.");
                }
                PairInspect::Expired => break,
                PairInspect::Ignored => {}
            }
        }
        if matched.is_some() {
            break;
        }
    }

    let Some(cand) = matched else {
        if json_stream {
            emit_json_line(&json!({ "event": "expired" }));
        }
        bail!("Pairing window EXPIRED with no valid pairing DM received.");
    };

    let (approved, chosen_label) = if json_stream {
        emit_json_line(&json!({ "event": "matched", "candidate": cand }));
        // Read single decision line from stdin: "approve [label]" or "reject"
        let decision_line = tokio::task::spawn_blocking(|| {
            let mut line = String::new();
            let stdin = io::stdin();
            let _ = stdin.lock().read_line(&mut line);
            line.trim().to_string()
        })
        .await?;
        if let Some(rest) = decision_line.strip_prefix("approve") {
            let typed = rest.trim().to_string();
            let lbl = if !typed.is_empty() {
                typed
            } else if let Some(l) = label_arg.filter(|s| !s.trim().is_empty()) {
                l
            } else if !cand.sender.is_empty() {
                cand.sender.clone()
            } else {
                cand.node_id_hex.clone()
            };
            (true, lbl)
        } else {
            (false, String::new())
        }
    } else {
        let proto = match cand.protocol {
            0 => "MeshCore",
            1 => "Meshtastic",
            _ => "Unknown",
        };
        println!("\nIncoming pairing request verified:");
        println!("  Node ID:   {} ({})", cand.node_id_hex, cand.node_id);
        println!("  Sender:    {}", if cand.sender.is_empty() { "(unknown)" } else { &cand.sender });
        println!("  Protocol:  {} · PKI encrypted: {}", proto, if cand.pki { "yes" } else { "no" });
        println!("  Signal:    RSSI {:.1} dBm · SNR {:.1} dB · {} hop(s)", cand.rssi, cand.snr, cand.hops);

        let ans = prompt("\nApprove and pin this device? [y/N]: ")?.to_ascii_lowercase();
        if ans != "y" && ans != "yes" {
            (false, String::new())
        } else {
            let lbl = match label_arg {
                Some(l) if !l.trim().is_empty() => l,
                _ => {
                    let def = if cand.sender.is_empty() { &cand.node_id_hex } else { &cand.sender };
                    let typed = prompt(&format!("Device label [{}]: ", def))?;
                    if typed.is_empty() { def.to_string() } else { typed }
                }
            };
            (true, lbl)
        }
    };

    if !approved {
        let _ = radio.send_direct_message(cand.node_id, "Pairing rejected by host operator.").await;
        if json_stream {
            emit_json_line(&json!({ "event": "rejected" }));
        } else {
            println!("Pairing rejected. No changes written.");
        }
        return Ok(());
    }

    let committed = commit_paired_peer(
        &mut cfg,
        &cand,
        Some(&chosen_label),
        role_enum,
        Some(&chosen_profile),
        require_pki,
        parsed_auth_mode,
    );
    save_secure_json(cfg_path, &cfg)?;

    let confirm_text = match parsed_auth_mode {
        AuthMode::PkiTrusted => format!(
            "Paired {} ({}, {}, PKI Trusted). Send 'status' or 'open <app>' directly (step-up OTP on high-priv).",
            cand.node_id_hex, chosen_label, chosen_profile
        ),
        AuthMode::Session => format!(
            "Paired {} ({}, {}, Timed Session). Scan TOTP on host, send 'auth <totp>' to unlock.",
            cand.node_id_hex, chosen_label, chosen_profile
        ),
        AuthMode::Totp => format!(
            "Paired {} ({}, {}). Scan TOTP on host, then send '<totp> status'.",
            cand.node_id_hex, chosen_label, chosen_profile
        ),
    };
    if let Err(err) = radio.send_direct_message(cand.node_id, &confirm_text).await {
        if !json_stream {
            eprintln!("  [warn] could not send LoRa confirm: {}", err);
        }
    }

    let qr = render_terminal_qr(&committed.otpauth_uri);
    if json_stream {
        emit_json_line(&json!({
            "event": "paired",
            "nodeId": committed.peer.node_id,
            "nodeIdHex": committed.peer.node_id_hex,
            "label": committed.peer.label,
            "profile": committed.peer.effective_profile_id(),
            "totpSecret": *committed.totp_secret,
            "otpauthUri": committed.otpauth_uri,
            "qr": qr.unwrap_or_default(),
        }));
    } else {
        println!(
            "\nPaired {} ({}) [profile={}] — saved to {} (chmod 0600).",
            cand.node_id_hex,
            chosen_label,
            chosen_profile,
            cfg_path.display()
        );
        println!("Running daemon will hot-reload automatically within ~1.5s.");
        println!("\nPer-device TOTP Secret (NEVER transmitted over LoRa — scan into your authenticator app):");
        println!("  Secret:  {}", *committed.totp_secret);
        println!("  URI:     {}\n", committed.otpauth_uri);
        if let Some(q) = qr {
            println!("{}", q);
        }
    }
    Ok(())
}

fn cmd_devices(cfg_path: &Path, json_out: bool) -> Result<()> {
    let cfg = load_or_default_config(cfg_path);
    if json_out {
        let list: Vec<Value> = cfg
            .security
            .allowed_peers
            .iter()
            .map(|p| {
                json!({
                    "nodeId": p.node_id,
                    "nodeIdHex": p.node_id_hex,
                    "label": p.label,
                    "role": p.role,
                    "profile": p.effective_profile_id(),
                    "requirePki": p.require_pki,
                    "authMode": p.auth_mode.as_str(),
                    "hasPerDeviceTotp": !p.totp_secret.is_empty(),
                    "pairedAt": p.paired_at,
                })
            })
            .collect();
        emit_json_line(&json!({ "devices": list }));
        return Ok(());
    }

    println!("Paired devices ({}):\n", cfg_path.display());
    if cfg.security.allowed_peers.is_empty() {
        println!("  (none paired yet — run: omarchy-mesh-bridge pair)");
        return Ok(());
    }
    for p in &cfg.security.allowed_peers {
        let key_mode = if p.totp_secret.is_empty() { "global TOTP" } else { "per-device TOTP" };
        let paired = p.paired_at.as_deref().map(|s| &s[..s.len().min(10)]).unwrap_or("-");
        println!(
            "  {}  {:20}  profile={:14}  auth={:11}  {}  paired={}",
            p.node_id_hex,
            p.label,
            p.effective_profile_id(),
            p.auth_mode.as_str(),
            key_mode,
            paired
        );
    }
    Ok(())
}

fn cmd_device_profile(cfg_path: &Path, node_id: &str, profile_id: &str, json_out: bool) -> Result<()> {
    let mut cfg = load_config(cfg_path)?;
    let Some(target) = parse_node_id(node_id) else {
        bail!("Invalid node ID '{}'", node_id);
    };
    let pid = profile_id.trim().to_string();
    if !cfg.security.profiles.contains_key(&pid) {
        bail!("Profile '{}' not found.", pid);
    }
    let Some(peer) = cfg.security.allowed_peers.iter_mut().find(|p| p.node_id == target) else {
        bail!("No paired device found matching '{}'", node_id);
    };
    peer.profile = pid.clone();
    peer.role = if pid == "observer" { PeerRole::Readonly } else { PeerRole::Owner };
    let hex = peer.node_id_hex.clone();
    save_secure_json(cfg_path, &cfg)?;
    if json_out {
        emit_json_line(&json!({ "ok": true, "nodeIdHex": hex, "profile": pid }));
    } else {
        println!("Updated {} profile to '{}'.", hex, pid);
    }
    Ok(())
}

fn cmd_device_auth(
    cfg_path: &Path,
    node_id: &str,
    auth_mode_raw: &str,
    require_pki: Option<bool>,
    json_out: bool,
) -> Result<()> {
    let mut cfg = load_config(cfg_path)?;
    let Some(target) = parse_node_id(node_id) else {
        bail!("Invalid node ID '{}'", node_id);
    };
    let Some(mode) = AuthMode::parse(auth_mode_raw) else {
        bail!("Invalid auth mode '{}'. Use 'pki-trusted', 'session', or 'totp'.", auth_mode_raw);
    };
    let Some(peer) = cfg.security.allowed_peers.iter_mut().find(|p| p.node_id == target) else {
        bail!("No paired device found matching '{}'", node_id);
    };
    peer.auth_mode = mode;
    if let Some(rp) = require_pki {
        peer.require_pki = rp || mode == AuthMode::PkiTrusted;
    } else if mode == AuthMode::PkiTrusted {
        peer.require_pki = true;
    }
    let hex = peer.node_id_hex.clone();
    let req_pki = peer.require_pki;
    save_secure_json(cfg_path, &cfg)?;
    if json_out {
        emit_json_line(&json!({
            "ok": true,
            "nodeIdHex": hex,
            "authMode": mode.as_str(),
            "requirePki": req_pki,
        }));
    } else {
        println!(
            "Updated {} auth mode to '{}' (requirePki={}).",
            hex,
            mode.as_str(),
            req_pki
        );
    }
    Ok(())
}

fn cmd_revoke(cfg_path: &Path, node_id: &str, json_out: bool) -> Result<()> {
    let mut cfg = load_config(cfg_path)?;
    let removed_id = revoke_paired_peer(&mut cfg, node_id)?;
    save_secure_json(cfg_path, &cfg)?;
    let hex = format_node_id_hex(removed_id);
    if json_out {
        emit_json_line(&json!({ "ok": true, "revoked": hex }));
    } else {
        println!("Revoked {} and wiped its TOTP key from {}.", hex, cfg_path.display());
        println!("Running daemon will drop all traffic from this device on its next poll.");
    }
    Ok(())
}

fn cmd_totp(cfg_path: &Path, target: Option<String>, json_out: bool) -> Result<()> {
    let cfg = load_config(cfg_path)?;
    let (secret, who) = if let Some(ref raw) = target {
        let Some(id) = parse_node_id(raw) else {
            bail!("Invalid node ID '{}'", raw);
        };
        let Some(peer) = cfg.security.allowed_peers.iter().find(|p| p.node_id == id) else {
            bail!("Paired peer '{}' not found", raw);
        };
        let s = if peer.totp_secret.is_empty() { &cfg.security.totp_secret } else { &peer.totp_secret };
        (s.as_str(), format!("{} ({})", peer.label, peer.node_id_hex))
    } else if let Some(first) = cfg.security.allowed_peers.first() {
        let s = if first.totp_secret.is_empty() { &cfg.security.totp_secret } else { &first.totp_secret };
        (s.as_str(), format!("{} ({})", first.label, first.node_id_hex))
    } else {
        (cfg.security.totp_secret.as_str(), "global".into())
    };

    if secret.is_empty() {
        bail!("No TOTP secret configured yet. Run: omarchy-mesh-bridge pair");
    }
    let now_ms = system_now_ms();
    let Some((code, _)) = totp_code(secret, now_ms, 0) else {
        bail!("Invalid Base32 TOTP secret");
    };
    let rem = 30 - ((now_ms / 1000) % 30);
    if json_out {
        emit_json_line(&json!({ "code": code, "remainingSec": rem, "device": who }));
    } else {
        println!("{}  (valid {}s · {})", code, rem, who);
    }
    Ok(())
}

async fn cmd_test(cfg_path: &Path, json_out: bool) -> Result<()> {
    if json_out {
        return cmd_status(cfg_path, true, true).await;
    }
    let cfg = load_config(cfg_path)?;
    println!(
        "Config: {} ({} paired device(s), mode={})",
        cfg_path.display(),
        cfg.security.allowed_peers.len(),
        cfg.security.host_mode
    );
    let radio = OffGridHttpAdapter::new(&cfg.radio)?;
    match radio.fetch_state().await {
        Ok(st) => println!(
            "Radio OK ({}): protocol={}, peers={}, msgs={}",
            cfg.radio.base_url,
            st.active_protocol,
            st.peers.len(),
            st.messages.len()
        ),
        Err(err) => eprintln!("Radio FAIL ({}): {}", cfg.radio.base_url, err),
    }
    if cfg.modc.enabled {
        let modc = ModcClient::new(&cfg.modc)?;
        match modc.ping().await {
            Ok(ver) => println!(
                "MODC OK ({}): {}",
                cfg.modc.base_url,
                ver.get("name")
                    .or_else(|| ver.get("version"))
                    .and_then(|v| v.as_str())
                    .unwrap_or("online")
            ),
            Err(err) => eprintln!("MODC FAIL ({}): {}", cfg.modc.base_url, err),
        }
    }
    Ok(())
}

async fn cmd_run(cfg_path: PathBuf) -> Result<()> {
    let cfg = load_config(&cfg_path)?;
    let radio: Arc<dyn RadioAdapter> = Arc::new(OffGridHttpAdapter::new(&cfg.radio)?);
    let omarchy_shared = Arc::new(RwLock::new(cfg.omarchy.clone()));
    let mut handlers: Vec<Box<dyn Handler>> = Vec::new();
    if cfg.modc.enabled {
        handlers.push(Box::new(ModcHandler::new(ModcClient::new(&cfg.modc)?)));
    }
    if cfg.omarchy.enabled {
        handlers.push(Box::new(OmarchyHandler::with_shared(
            omarchy_shared.clone(),
            !cfg.modc.enabled,
        )));
    }

    let radio_url = cfg.radio.base_url.clone();
    let poll_ms = cfg.radio.poll_interval_ms;
    let mode = cfg.security.host_mode.clone();
    let mut daemon = BridgeDaemon::new(cfg, Some(cfg_path), radio, handlers).with_omarchy_shared(omarchy_shared);
    println!("[bridge] Listening on {} (poll {}ms, hostMode={})", radio_url, poll_ms, mode);

    let mut ticker = tokio::time::interval(Duration::from_millis(poll_ms));
    loop {
        tokio::select! {
            _ = ticker.tick() => {
                if let Err(err) = daemon.poll_once(system_now_ms()).await {
                    eprintln!("[bridge] poll error: {}", err);
                }
            }
            _ = tokio::signal::ctrl_c() => {
                println!("\n[bridge] Shutting down.");
                break;
            }
        }
    }
    Ok(())
}

#[tokio::main]
async fn main() -> Result<()> {
    let cli = Cli::parse();
    let cfg_path = cli.config.unwrap_or_else(default_config_path);
    match cli.command {
        Commands::Init { defaults } => cmd_init(&cfg_path, defaults),
        Commands::Status { json, live } => cmd_status(&cfg_path, json, live).await,
        Commands::Mode { value, json } => cmd_mode(&cfg_path, value, json),
        Commands::Profiles { action } => cmd_profiles(&cfg_path, action),
        Commands::Tasks { action } => cmd_tasks(&cfg_path, action),
        Commands::DesktopApps { json } => cmd_desktop_apps(json),
        Commands::Audit { limit, json } => cmd_audit(&cfg_path, limit, json),
        Commands::Settings {
            json,
            radio_url,
            modc_url,
            poll_ms,
            modc_enabled,
            omarchy_enabled,
            omarchy_allow_lock,
            omarchy_allow_notify,
            omarchy_allow_theme,
            omarchy_allow_controls,
            omarchy_allow_power,
            require_pki,
            require_totp_for_reads,
            session_ttl_sec,
            pin,
            clear_pin,
            device_token,
        } => cmd_settings(
            &cfg_path,
            json,
            radio_url,
            modc_url,
            poll_ms,
            modc_enabled,
            omarchy_enabled,
            omarchy_allow_lock,
            omarchy_allow_notify,
            omarchy_allow_theme,
            omarchy_allow_controls,
            omarchy_allow_power,
            require_pki,
            require_totp_for_reads,
            session_ttl_sec,
            pin,
            clear_pin,
            device_token,
        ),
        Commands::Pair {
            label,
            ttl,
            role,
            profile,
            require_pki,
            auth_mode,
            json_stream,
        } => cmd_pair(&cfg_path, label, ttl, role, profile, require_pki, auth_mode, json_stream).await,
        Commands::Devices { json } => cmd_devices(&cfg_path, json),
        Commands::DeviceProfile { node_id, profile_id, json } => {
            cmd_device_profile(&cfg_path, &node_id, &profile_id, json)
        }
        Commands::DeviceAuth { node_id, auth_mode, require_pki, json } => {
            cmd_device_auth(&cfg_path, &node_id, &auth_mode, require_pki, json)
        }
        Commands::Revoke { node_id, json } => cmd_revoke(&cfg_path, &node_id, json),
        Commands::Totp { node_id, json } => cmd_totp(&cfg_path, node_id, json),
        Commands::Test { json } => cmd_test(&cfg_path, json).await,
        Commands::Run => cmd_run(cfg_path).await,
    }
}
