use anyhow::{bail, Result};
use clap::{Parser, Subcommand, ValueEnum};
use omarchy_mesh_bridge::config::{
    default_config_path, default_tasks_path, format_node_id_hex, load_config, parse_node_id,
    save_secure_json, Config, PeerEntry, PeerRole,
};
use omarchy_mesh_bridge::daemon::{system_now_ms, BridgeDaemon};
use omarchy_mesh_bridge::handlers::{modc::ModcHandler, omarchy::OmarchyHandler, Handler};
use omarchy_mesh_bridge::modc_client::ModcClient;
use omarchy_mesh_bridge::pairing::{commit_paired_peer, revoke_paired_peer, PairInspect, PairingSession};
use omarchy_mesh_bridge::radio::offgrid_http::OffGridHttpAdapter;
use omarchy_mesh_bridge::radio::RadioAdapter;
use omarchy_mesh_bridge::totp::{build_totp_uri, generate_totp_secret, render_terminal_qr, totp_code};
use std::fs;
use std::io::{self, Write};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::sync::Arc;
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
enum Commands {
    /// Interactive setup wizard (creates chmod 0600 config.json)
    Init,
    /// Open a timed single-use LoRa DM pairing window (generates per-device TOTP locally)
    Pair {
        #[arg(long)]
        label: Option<String>,
        #[arg(long, default_value_t = 120)]
        ttl: u64,
        #[arg(long, value_enum, default_value_t = CliRole::Owner)]
        role: CliRole,
        #[arg(long)]
        require_pki: bool,
    },
    /// List all paired LoRa devices and their roles
    Devices,
    /// Immediately revoke a lost/stolen device by node ID (e.g. !20edcf8f)
    Revoke { node_id: String },
    /// Print current 6-digit TOTP code for a paired device (or first device)
    Totp { node_id: Option<String> },
    /// Verify connectivity to your home Off-Grid OS radio & local MODC
    Test,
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

fn cmd_init(cfg_path: &Path) -> Result<()> {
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

    let mut initial_secret = None;
    let mut initial_uri = None;
    if !peer_raw.is_empty() {
        let Some(node_id) = parse_node_id(&peer_raw) else {
            bail!("Invalid node ID '{}'. Use hex like !20edcf8f or uint32.", peer_raw);
        };
        let label = {
            let s = prompt("Field device label [My T-Deck Plus]: ")?;
            if s.is_empty() { "My T-Deck Plus".into() } else { s }
        };
        let sec = generate_totp_secret();
        let hex = format_node_id_hex(node_id);
        let uri = build_totp_uri(&sec, &format!("{} ({})", label, hex), "OmarchyMeshBridge");
        cfg.security.allowed_peers.push(PeerEntry {
            node_id,
            node_id_hex: hex,
            label,
            role: PeerRole::Owner,
            totp_secret: (*sec).clone(),
            require_pki: false,
            paired_at: Some(chrono::Utc::now().to_rfc3339()),
        });
        initial_secret = Some(sec);
        initial_uri = Some(uri);
    }

    save_secure_json(cfg_path, &cfg.normalize())?;

    let tasks_path = default_tasks_path();
    if !tasks_path.exists() {
        if let Some(parent) = tasks_path.parent() {
            let _ = fs::create_dir_all(parent);
            let _ = fs::set_permissions(parent, fs::Permissions::from_mode(0o700));
        }
        let sample = serde_json::json!({
            "tasks": {
                "uptime": { "description": "Host uptime", "tier": "read", "exec": ["uptime", "-p"], "timeoutMs": 5000 }
            }
        });
        let _ = save_secure_json(&tasks_path, &sample);
    }

    println!("\nSaved config (chmod 0600): {}", cfg_path.display());
    if let (Some(sec), Some(uri)) = (initial_secret, initial_uri) {
        println!("\nTOTP Secret:\n  {}\nOTPAuth URI:\n  {}\n", *sec, uri);
        if let Some(qr) = render_terminal_qr(&uri) {
            println!("{}", qr);
        }
    } else {
        println!("\nNext step — pair your field radio over an encrypted LoRa DM:");
        println!("  omarchy-mesh-bridge pair --label \"My T-Deck Plus\"\n");
    }
    Ok(())
}

async fn cmd_pair(
    cfg_path: &Path,
    label_arg: Option<String>,
    ttl: u64,
    role: CliRole,
    require_pki: bool,
) -> Result<()> {
    let mut cfg = load_config(cfg_path)?;
    let radio = OffGridHttpAdapter::new(&cfg.radio)?;
    let initial = radio.fetch_state().await?;
    let mut last_seq = initial.messages.iter().map(|m| m.seq_id).max().unwrap_or(0);

    let role_enum = match role {
        CliRole::Owner => PeerRole::Owner,
        CliRole::Readonly => PeerRole::Readonly,
    };
    let role_str = match role_enum {
        PeerRole::Owner => "owner",
        PeerRole::Readonly => "readonly",
    };

    let mut session = PairingSession::new(ttl, 3, system_now_ms(), None);
    println!("\n╔══════════════════════════════════════════════════════════╗");
    println!("║         Omarchy Mesh Bridge — Secure Device Pair         ║");
    println!("╚══════════════════════════════════════════════════════════╝");
    println!("  Radio:     {}", cfg.radio.base_url);
    println!("  Role:      {}{}", role_str, if require_pki { " (PKI required)" } else { "" });
    println!("  Window:    {}s (single-use, aborts after 3 bad codes)", session.remaining_sec(system_now_ms()));
    println!("\n  From your T-Deck or phone, send a DIRECT MESSAGE to your home gateway:\n");
    println!("      PAIR {}\n", session.code);
    println!("  Waiting for pairing DM (Ctrl+C to cancel)...");

    let mut matched = None;
    while session.is_open(system_now_ms()) {
        tokio::time::sleep(Duration::from_secs(1)).await;
        let st = match radio.fetch_state().await {
            Ok(s) => s,
            Err(err) => {
                eprintln!("  [poll warning] {}", err);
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
                    println!(
                        "  [warn] Rejected invalid pairing code from {} ({}/{})",
                        format_node_id_hex(msg.peer_node_id),
                        wrong,
                        max
                    );
                }
                PairInspect::AbortedTooManyBadCodes => {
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
        bail!("Pairing window EXPIRED with no valid pairing DM received.");
    };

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
        println!("Pairing rejected. No changes written.");
        let _ = radio.send_direct_message(cand.node_id, "Pairing rejected by host operator.").await;
        return Ok(());
    }

    let chosen_label = match label_arg {
        Some(l) if !l.trim().is_empty() => l,
        _ => {
            let def = if cand.sender.is_empty() { &cand.node_id_hex } else { &cand.sender };
            let typed = prompt(&format!("Device label [{}]: ", def))?;
            if typed.is_empty() { def.to_string() } else { typed }
        }
    };

    let committed = commit_paired_peer(&mut cfg, &cand, Some(&chosen_label), role_enum, require_pki);
    save_secure_json(cfg_path, &cfg)?;

    let confirm_text = format!(
        "Paired {} ({}, {}). Scan TOTP on host, then send '<totp> status'.",
        cand.node_id_hex, chosen_label, role_str
    );
    if let Err(err) = radio.send_direct_message(cand.node_id, &confirm_text).await {
        eprintln!("  [warn] could not send LoRa confirm: {}", err);
    }

    println!("\nPaired {} ({}) [{}] — saved to {} (chmod 0600).", cand.node_id_hex, chosen_label, role_str, cfg_path.display());
    println!("Running daemon will hot-reload automatically within ~1.5s.");
    println!("\nPer-device TOTP Secret (NEVER transmitted over LoRa — scan into your authenticator app):");
    println!("  Secret:  {}", *committed.totp_secret);
    println!("  URI:     {}\n", committed.otpauth_uri);
    if let Some(qr) = render_terminal_qr(&committed.otpauth_uri) {
        println!("{}", qr);
    }
    Ok(())
}

fn cmd_devices(cfg_path: &Path) -> Result<()> {
    let cfg = load_config(cfg_path)?;
    println!("Paired devices ({}):\n", cfg_path.display());
    if cfg.security.allowed_peers.is_empty() {
        println!("  (none paired yet — run: omarchy-mesh-bridge pair)");
        return Ok(());
    }
    for p in &cfg.security.allowed_peers {
        let role = match p.role {
            PeerRole::Owner => "owner",
            PeerRole::Readonly => "readonly",
        };
        let key_mode = if p.totp_secret.is_empty() { "global TOTP" } else { "per-device TOTP" };
        let paired = p.paired_at.as_deref().map(|s| &s[..s.len().min(10)]).unwrap_or("-");
        println!("  {}  {:20}  role={:8}  {}  paired={}", p.node_id_hex, p.label, role, key_mode, paired);
    }
    Ok(())
}

fn cmd_revoke(cfg_path: &Path, node_id: &str) -> Result<()> {
    let mut cfg = load_config(cfg_path)?;
    let removed_id = revoke_paired_peer(&mut cfg, node_id)?;
    save_secure_json(cfg_path, &cfg)?;
    println!("Revoked {} and wiped its TOTP key from {}.", format_node_id_hex(removed_id), cfg_path.display());
    println!("Running daemon will drop all traffic from this device on its next poll.");
    Ok(())
}

fn cmd_totp(cfg_path: &Path, target: Option<String>) -> Result<()> {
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
    println!("{}  (valid {}s · {})", code, rem, who);
    Ok(())
}

async fn cmd_test(cfg_path: &Path) -> Result<()> {
    let cfg = load_config(cfg_path)?;
    println!("Config: {} ({} paired device(s))", cfg_path.display(), cfg.security.allowed_peers.len());
    let radio = OffGridHttpAdapter::new(&cfg.radio)?;
    match radio.fetch_state().await {
        Ok(st) => println!("Radio OK ({}): protocol={}, peers={}, msgs={}", cfg.radio.base_url, st.active_protocol, st.peers.len(), st.messages.len()),
        Err(err) => eprintln!("Radio FAIL ({}): {}", cfg.radio.base_url, err),
    }
    if cfg.modc.enabled {
        let modc = ModcClient::new(&cfg.modc)?;
        match modc.ping().await {
            Ok(ver) => println!("MODC OK ({}): {}", cfg.modc.base_url, ver.get("name").or_else(|| ver.get("version")).and_then(|v| v.as_str()).unwrap_or("online")),
            Err(err) => eprintln!("MODC FAIL ({}): {}", cfg.modc.base_url, err),
        }
    }
    Ok(())
}

async fn cmd_run(cfg_path: PathBuf) -> Result<()> {
    let cfg = load_config(&cfg_path)?;
    let radio: Arc<dyn RadioAdapter> = Arc::new(OffGridHttpAdapter::new(&cfg.radio)?);
    let mut handlers: Vec<Box<dyn Handler>> = Vec::new();
    if cfg.modc.enabled {
        handlers.push(Box::new(ModcHandler::new(ModcClient::new(&cfg.modc)?)));
    }
    if cfg.omarchy.enabled {
        handlers.push(Box::new(OmarchyHandler::new(cfg.omarchy.clone())));
    }

    let radio_url = cfg.radio.base_url.clone();
    let poll_ms = cfg.radio.poll_interval_ms;
    let mut daemon = BridgeDaemon::new(cfg, Some(cfg_path), radio, handlers);
    println!("[bridge] Listening on {} (poll {}ms)", radio_url, poll_ms);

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
        Commands::Init => cmd_init(&cfg_path),
        Commands::Pair { label, ttl, role, require_pki } => cmd_pair(&cfg_path, label, ttl, role, require_pki).await,
        Commands::Devices => cmd_devices(&cfg_path),
        Commands::Revoke { node_id } => cmd_revoke(&cfg_path, &node_id),
        Commands::Totp { node_id } => cmd_totp(&cfg_path, node_id),
        Commands::Test => cmd_test(&cfg_path).await,
        Commands::Run => cmd_run(cfg_path).await,
    }
}
