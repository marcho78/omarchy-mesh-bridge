use omarchy_mesh_bridge::config::{save_secure_json, AuthMode, Config, PeerRole};
use omarchy_mesh_bridge::daemon::BridgeDaemon;
use omarchy_mesh_bridge::handlers::{modc::ModcHandler, omarchy::OmarchyHandler, Handler};
use omarchy_mesh_bridge::modc_client::ModcClient;
use omarchy_mesh_bridge::pairing::{commit_paired_peer, revoke_paired_peer, PairingCandidate};
use omarchy_mesh_bridge::radio::offgrid_http::OffGridHttpAdapter;
use omarchy_mesh_bridge::radio::{MeshMessage, RadioAdapter};
use omarchy_mesh_bridge::totp::totp_code;
use serde_json::{json, Value};
use std::sync::{Arc, Mutex};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;

async fn spawn_http_mock<F>(handler: F) -> String
where
    F: Fn(&str, &str, &str, &str) -> (u16, Value) + Send + Sync + 'static,
{
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let handler = Arc::new(handler);

    tokio::spawn(async move {
        loop {
            let Ok((mut socket, _)) = listener.accept().await else { break };
            let h = handler.clone();
            tokio::spawn(async move {
                let mut buf = vec![0u8; 32_768];
                let n = socket.read(&mut buf).await.unwrap_or(0);
                if n == 0 {
                    return;
                }
                let raw = String::from_utf8_lossy(&buf[..n]);
                let mut parts = raw.splitn(2, "\r\n\r\n");
                let head = parts.next().unwrap_or("");
                let body = parts.next().unwrap_or("");
                let mut lines = head.lines();
                let req_line = lines.next().unwrap_or("");
                let mut rparts = req_line.split_whitespace();
                let method = rparts.next().unwrap_or("GET");
                let path = rparts.next().unwrap_or("/");
                let mut auth_hdr = String::new();
                for line in lines {
                    if let Some((k, v)) = line.split_once(':') {
                        if k.eq_ignore_ascii_case("authorization") {
                            auth_hdr = v.trim().to_string();
                        }
                    }
                }
                let (status, json_body) = h(method, path, &auth_hdr, body);
                let payload = serde_json::to_string(&json_body).unwrap();
                let resp = format!(
                    "HTTP/1.1 {} OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                    status,
                    payload.len(),
                    payload
                );
                let _ = socket.write_all(resp.as_bytes()).await;
            });
        }
    });

    format!("http://{}", addr)
}

#[tokio::test]
async fn end_to_end_pairing_hot_reload_totp_replay_modc_and_omarchy() {
    let dir = std::env::temp_dir().join(format!("omarchy-bridge-rs-test-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();
    let cfg_path = dir.join("config.json");
    let tasks_path = dir.join("tasks.json");
    std::fs::write(
        &tasks_path,
        serde_json::to_string(&json!({
            "tasks": {
                "echo-ok": { "tier": "read", "exec": ["echo", "omarchy-rust-ok"], "timeoutMs": 3000 }
            }
        }))
        .unwrap(),
    )
    .unwrap();

    const PEER_A: u32 = 0x20edcf8f;
    const PEER_B: u32 = 0x14dc7ecb;
    const STRANGER: u32 = 0xdeadbeef;
    let mut clock: u64 = 1_700_000_005_000;

    let inbox: Arc<Mutex<Vec<MeshMessage>>> = Arc::new(Mutex::new(vec![MeshMessage {
        seq_id: 1,
        protocol: 1,
        is_channel: false,
        peer_node_id: PEER_A,
        outgoing: false,
        pki: true,
        text: "stale history".into(),
        ..Default::default()
    }]));
    let replies: Arc<Mutex<Vec<Value>>> = Arc::new(Mutex::new(Vec::new()));

    let radio_url = {
        let inbox = inbox.clone();
        let replies = replies.clone();
        spawn_http_mock(move |method, path, _auth, body| {
            if method == "GET" && path == "/api/v1/mesh/state" {
                let msgs = inbox.lock().unwrap().clone();
                return (200, json!({ "activeProtocol": 1, "revision": msgs.len(), "peers": [], "messages": msgs }));
            }
            if method == "POST" && path == "/api/v1/mesh/send" {
                let parsed: Value = serde_json::from_str(body).unwrap_or(Value::Null);
                replies.lock().unwrap().push(parsed);
                return (200, json!({ "ok": true }));
            }
            (404, json!({ "error": "not found" }))
        })
        .await
    };

    let restarted: Arc<Mutex<Vec<Value>>> = Arc::new(Mutex::new(Vec::new()));
    let token_refreshed = Arc::new(Mutex::new(false));
    let modc_url = {
        let restarted = restarted.clone();
        let token_refreshed = token_refreshed.clone();
        spawn_http_mock(move |_method, path, auth, body| {
            let proc = path.trim_start_matches("/trpc/").split('?').next().unwrap_or("");
            if proc == "system.version" {
                return (200, json!({ "result": { "data": { "version": "2.1.0", "name": "MODC 2.1.0" } } }));
            }
            if proc == "user.refreshNativeAccess" {
                let v: Value = serde_json::from_str(body).unwrap_or(Value::Null);
                if v.get("deviceToken").and_then(Value::as_str) == Some("dev-tok-123") {
                    *token_refreshed.lock().unwrap() = true;
                    return (200, json!({ "result": { "data": { "accessToken": "fresh-tok" } } }));
                }
                return (401, json!({ "error": { "message": "bad device token" } }));
            }
            if auth != "Bearer fresh-tok" || !*token_refreshed.lock().unwrap() {
                return (401, json!({ "error": { "message": "Invalid token" } }));
            }
            if proc == "system.stats" {
                return (
                    200,
                    json!({ "result": { "data": { "uptime": 90061, "cpu": { "percent": 11.4 }, "memory": { "used": 19327352832u64, "total": 68719476736u64 }, "temp": { "celsius": 44 } } } }),
                );
            }
            if proc == "apps.restart" {
                restarted.lock().unwrap().push(serde_json::from_str(body).unwrap_or(Value::Null));
                return (200, json!({ "result": { "data": { "ok": true } } }));
            }
            (404, json!({ "error": { "message": "unknown proc" } }))
        })
        .await
    };

    let mut cfg = Config::default().normalize();
    cfg.radio.base_url = radio_url;
    cfg.security.pin = "4321".into();
    cfg.modc.base_url = modc_url;
    cfg.modc.device_token = "dev-tok-123".into();
    cfg.modc.access_token = "expired-tok".into();
    cfg.omarchy.tasks_file = tasks_path.to_string_lossy().into_owned();
    cfg.state_file = dir.join("state.json").to_string_lossy().into_owned();
    cfg.audit_log_file = dir.join("audit.jsonl").to_string_lossy().into_owned();
    save_secure_json(&cfg_path, &cfg).unwrap();

    let radio: Arc<dyn RadioAdapter> = Arc::new(OffGridHttpAdapter::new(&cfg.radio).unwrap());
    let handlers: Vec<Box<dyn Handler>> = vec![
        Box::new(ModcHandler::new(ModcClient::new(&cfg.modc).unwrap())),
        Box::new(OmarchyHandler::new(cfg.omarchy.clone())),
    ];
    let mut daemon = BridgeDaemon::new(cfg.clone(), Some(cfg_path.clone()), radio, handlers);

    // 1. Seed skips stale history
    assert_eq!(daemon.poll_once(clock).await.unwrap(), 0);
    assert!(replies.lock().unwrap().is_empty());

    // 2. Pair PEER_A (owner) and PEER_B (readonly) on disk -> daemon hot-reloads!
    tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    let pair_a = commit_paired_peer(
        &mut cfg,
        &PairingCandidate { node_id: PEER_A, node_id_hex: "!20edcf8f".into(), sender: "T-Deck".into(), protocol: 1, pki: true, rssi: -60.0, snr: 10.0, hops: 0 },
        Some("T-Deck"),
        PeerRole::Owner,
        Some("home-admin"),
        false,
        AuthMode::Totp,
    );
    let pair_b = commit_paired_peer(
        &mut cfg,
        &PairingCandidate { node_id: PEER_B, node_id_hex: "!14dc7ecb".into(), sender: "Family".into(), protocol: 1, pki: true, rssi: -65.0, snr: 9.0, hops: 0 },
        Some("Family"),
        PeerRole::Readonly,
        None,
        false,
        AuthMode::Totp,
    );
    save_secure_json(&cfg_path, &cfg).unwrap();

    // Public channel & stranger DM silently dropped
    let (code_a1, _) = totp_code(&pair_a.totp_secret, clock, 0).unwrap();
    let (code_b1, _) = totp_code(&pair_b.totp_secret, clock, 0).unwrap();
    {
        let mut q = inbox.lock().unwrap();
        q.push(MeshMessage { seq_id: 2, is_channel: true, peer_node_id: PEER_A, text: format!("{} status", code_a1), ..Default::default() });
        q.push(MeshMessage { seq_id: 3, is_channel: false, peer_node_id: STRANGER, text: format!("{} status", code_a1), ..Default::default() });
        // Valid PEER_A status (triggers automatic 401 -> refreshNativeAccess!)
        q.push(MeshMessage { seq_id: 4, is_channel: false, peer_node_id: PEER_A, pki: true, text: format!("{} status", code_a1), ..Default::default() });
        // Replay of exact same code_a1 must fail!
        q.push(MeshMessage { seq_id: 5, is_channel: false, peer_node_id: PEER_A, pki: true, text: format!("{} status", code_a1), ..Default::default() });
        // Readonly PEER_B can read status but is blocked from write!
        q.push(MeshMessage { seq_id: 6, is_channel: false, peer_node_id: PEER_B, pki: true, text: format!("{} status", code_b1), ..Default::default() });
        q.push(MeshMessage { seq_id: 7, is_channel: false, peer_node_id: PEER_B, pki: true, text: format!("{} app restart jellyfin", code_b1), ..Default::default() });
    }
    daemon.poll_once(clock).await.unwrap();

    {
        let sent = replies.lock().unwrap();
        assert_eq!(sent.len(), 4);
        assert!(sent[0]["text"].as_str().unwrap().contains("MODC 2.1.0 · up 1d1h · CPU 11% · RAM 18G/64G · 44C"));
        assert!(sent[1]["text"].as_str().unwrap().contains("DENIED: totp_replay_rejected"));
        assert!(sent[2]["text"].as_str().unwrap().contains("MODC 2.1.0"));
        assert!(sent[3]["text"].as_str().unwrap().contains("DENIED: forbidden_readonly_peer"));
    }

    // 3. 2-step challenge + PIN executes mutating MODC app restart
    inbox.lock().unwrap().push(MeshMessage { seq_id: 8, is_channel: false, peer_node_id: PEER_A, text: "app restart jellyfin".into(), ..Default::default() });
    daemon.poll_once(clock).await.unwrap();
    let nonce = {
        let sent = replies.lock().unwrap();
        let ch = sent[4]["text"].as_str().unwrap();
        let pos = ch.find("OK ").unwrap() + 3;
        ch[pos..pos + 4].to_string()
    };
    inbox.lock().unwrap().push(MeshMessage { seq_id: 9, is_channel: false, peer_node_id: PEER_A, text: format!("OK {} 4321", nonce), ..Default::default() });
    daemon.poll_once(clock).await.unwrap();
    assert_eq!(*restarted.lock().unwrap(), vec![json!({ "appId": "jellyfin" })]);

    // 4. Allowlisted Omarchy task runs; unlisted task rejected
    clock += 31_000;
    let (code_a2, _) = totp_code(&pair_a.totp_secret, clock, 0).unwrap();
    inbox.lock().unwrap().push(MeshMessage { seq_id: 10, is_channel: false, peer_node_id: PEER_A, text: format!("{} omarchy run echo-ok", code_a2), ..Default::default() });
    daemon.poll_once(clock).await.unwrap();
    assert!(replies.lock().unwrap().last().unwrap()["text"].as_str().unwrap().contains("OK(echo-ok): omarchy-rust-ok"));

    clock += 31_000;
    let (code_a3, _) = totp_code(&pair_a.totp_secret, clock, 0).unwrap();
    inbox.lock().unwrap().push(MeshMessage { seq_id: 11, is_channel: false, peer_node_id: PEER_A, text: format!("{} omarchy run evil-cmd", code_a3), ..Default::default() });
    daemon.poll_once(clock).await.unwrap();
    assert!(replies.lock().unwrap().last().unwrap()["text"].as_str().unwrap().contains("ERR: unknown task"));

    // 4b. Host Mode ceiling ("profile:observer") blocks write even for home-admin PEER_A, then "paused" blocks reads too
    tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    cfg.security.host_mode = "profile:observer".into();
    save_secure_json(&cfg_path, &cfg).unwrap();
    clock += 31_000;
    let (code_a3b, _) = totp_code(&pair_a.totp_secret, clock, 0).unwrap();
    inbox.lock().unwrap().push(MeshMessage { seq_id: 12, is_channel: false, peer_node_id: PEER_A, text: format!("{} app restart jellyfin", code_a3b), ..Default::default() });
    daemon.poll_once(clock).await.unwrap();
    assert!(replies.lock().unwrap().last().unwrap()["text"].as_str().unwrap().contains("DENIED: blocked_by_host_mode"));

    tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    cfg.security.host_mode = "paused".into();
    save_secure_json(&cfg_path, &cfg).unwrap();
    clock += 31_000;
    let (code_a3c, _) = totp_code(&pair_a.totp_secret, clock, 0).unwrap();
    inbox.lock().unwrap().push(MeshMessage { seq_id: 13, is_channel: false, peer_node_id: PEER_A, text: format!("{} status", code_a3c), ..Default::default() });
    daemon.poll_once(clock).await.unwrap();
    assert!(replies.lock().unwrap().last().unwrap()["text"].as_str().unwrap().contains("DENIED: bridge_paused"));

    // Restore normal mode before testing revocation
    tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    cfg.security.host_mode = "normal".into();
    save_secure_json(&cfg_path, &cfg).unwrap();

    // 5. Revoke PEER_A on disk -> next poll hot-reloads & drops PEER_A silently!
    tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    revoke_paired_peer(&mut cfg, "!20edcf8f").unwrap();
    save_secure_json(&cfg_path, &cfg).unwrap();
    let count_before = replies.lock().unwrap().len();
    clock += 31_000;
    let (code_a4, _) = totp_code(&pair_a.totp_secret, clock, 0).unwrap();
    inbox.lock().unwrap().push(MeshMessage { seq_id: 14, is_channel: false, peer_node_id: PEER_A, text: format!("{} status", code_a4), ..Default::default() });
    daemon.poll_once(clock).await.unwrap();
    assert_eq!(replies.lock().unwrap().len(), count_before);

    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn end_to_end_pki_trusted_and_timed_session_flows() {
    let dir = std::env::temp_dir().join(format!("omarchy-bridge-auth-modes-test-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();
    let cfg_path = dir.join("config.json");
    let tasks_path = dir.join("tasks.json");
    std::fs::write(
        &tasks_path,
        serde_json::to_string(&json!({
            "tasks": {
                "ping-task": { "tier": "write", "exec": ["echo", "pong-zero-otp"], "timeoutMs": 3000 }
            }
        }))
        .unwrap(),
    )
    .unwrap();

    const PEER_PKI: u32 = 0x20edcf8f;
    const PEER_SESS: u32 = 0x14dc7ecb;
    let mut clock: u64 = 1_700_000_005_000;

    let inbox: Arc<Mutex<Vec<MeshMessage>>> = Arc::new(Mutex::new(Vec::new()));
    let replies: Arc<Mutex<Vec<Value>>> = Arc::new(Mutex::new(Vec::new()));

    let radio_url = {
        let inbox = inbox.clone();
        let replies = replies.clone();
        spawn_http_mock(move |method, path, _auth, body| {
            if method == "GET" && path == "/api/v1/mesh/state" {
                let msgs = inbox.lock().unwrap().clone();
                return (200, json!({ "activeProtocol": 1, "revision": msgs.len(), "peers": [], "messages": msgs }));
            }
            if method == "POST" && path == "/api/v1/mesh/send" {
                let parsed: Value = serde_json::from_str(body).unwrap_or(Value::Null);
                replies.lock().unwrap().push(parsed);
                return (200, json!({ "ok": true }));
            }
            (404, json!({ "error": "not found" }))
        })
        .await
    };

    let mut cfg = Config::default().normalize();
    cfg.radio.base_url = radio_url;
    cfg.modc.enabled = false;
    cfg.omarchy.tasks_file = tasks_path.to_string_lossy().into_owned();
    cfg.security.session_ttl_sec = 900;
    cfg.state_file = dir.join("state.json").to_string_lossy().into_owned();
    cfg.audit_log_file = dir.join("audit.jsonl").to_string_lossy().into_owned();

    let _pair_pki = commit_paired_peer(
        &mut cfg,
        &PairingCandidate { node_id: PEER_PKI, node_id_hex: "!20edcf8f".into(), sender: "T-Deck".into(), protocol: 1, pki: true, rssi: -60.0, snr: 10.0, hops: 0 },
        Some("T-Deck"),
        PeerRole::Owner,
        Some("home-admin"),
        true,
        AuthMode::PkiTrusted,
    );
    let pair_sess = commit_paired_peer(
        &mut cfg,
        &PairingCandidate { node_id: PEER_SESS, node_id_hex: "!14dc7ecb".into(), sender: "Phone".into(), protocol: 1, pki: true, rssi: -62.0, snr: 9.0, hops: 0 },
        Some("Phone"),
        PeerRole::Owner,
        Some("home-admin"),
        false,
        AuthMode::Session,
    );
    save_secure_json(&cfg_path, &cfg).unwrap();

    let radio: Arc<dyn RadioAdapter> = Arc::new(OffGridHttpAdapter::new(&cfg.radio).unwrap());
    let handlers: Vec<Box<dyn Handler>> = vec![Box::new(OmarchyHandler::with_shared(
        std::sync::Arc::new(std::sync::RwLock::new(cfg.omarchy.clone())),
        true,
    ))];
    let mut daemon = BridgeDaemon::new(cfg.clone(), Some(cfg_path.clone()), radio, handlers);
    assert_eq!(daemon.poll_once(clock).await.unwrap(), 0);

    // 1. PEER_PKI runs routine write task with ZERO OTP over PKI DM!
    inbox.lock().unwrap().push(MeshMessage {
        seq_id: 2,
        protocol: 1,
        is_channel: false,
        peer_node_id: PEER_PKI,
        pki: true,
        text: "ping-task".into(),
        ..Default::default()
    });
    // Non-PKI packet from PEER_PKI is dropped by envelope require_pki=true
    inbox.lock().unwrap().push(MeshMessage {
        seq_id: 3,
        protocol: 1,
        is_channel: false,
        peer_node_id: PEER_PKI,
        pki: false,
        text: "ping-task".into(),
        ..Default::default()
    });
    daemon.poll_once(clock).await.unwrap();
    {
        let sent = replies.lock().unwrap();
        assert_eq!(sent.len(), 1);
        assert!(sent[0]["text"].as_str().unwrap().contains("OK(ping-task): pong-zero-otp"));
    }

    // 2. PEER_SESS unlocks once with "auth <totp>", fires 2 bare commands back-to-back, then "logout" locks it!
    let (code_s1, _) = totp_code(&pair_sess.totp_secret, clock, 0).unwrap();
    {
        let mut q = inbox.lock().unwrap();
        q.push(MeshMessage { seq_id: 4, protocol: 1, is_channel: false, peer_node_id: PEER_SESS, pki: true, text: "ping-task".into(), ..Default::default() });
        q.push(MeshMessage { seq_id: 5, protocol: 1, is_channel: false, peer_node_id: PEER_SESS, pki: true, text: format!("auth {}", code_s1), ..Default::default() });
        q.push(MeshMessage { seq_id: 6, protocol: 1, is_channel: false, peer_node_id: PEER_SESS, pki: true, text: "ping-task".into(), ..Default::default() });
        q.push(MeshMessage { seq_id: 7, protocol: 1, is_channel: false, peer_node_id: PEER_SESS, pki: true, text: "tasks".into(), ..Default::default() });
        q.push(MeshMessage { seq_id: 8, protocol: 1, is_channel: false, peer_node_id: PEER_SESS, pki: true, text: "logout".into(), ..Default::default() });
        q.push(MeshMessage { seq_id: 9, protocol: 1, is_channel: false, peer_node_id: PEER_SESS, pki: true, text: "ping-task".into(), ..Default::default() });
    }
    clock += 2_000;
    daemon.poll_once(clock).await.unwrap();
    {
        let sent = replies.lock().unwrap();
        assert_eq!(sent.len(), 7);
        assert!(sent[1]["text"].as_str().unwrap().contains("DENIED: totp_required"));
        assert!(sent[2]["text"].as_str().unwrap().contains("OK: unlocked for 15m"));
        assert!(sent[3]["text"].as_str().unwrap().contains("OK(ping-task): pong-zero-otp"));
        assert!(sent[4]["text"].as_str().unwrap().contains("Tasks: ping-task"));
        assert!(sent[5]["text"].as_str().unwrap().contains("OK: session locked"));
        assert!(sent[6]["text"].as_str().unwrap().contains("DENIED: totp_required"));
    }

    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn end_to_end_speed_dial_menu_fuzzy_and_did_you_mean() {
    let dir = std::env::temp_dir().join(format!("omarchy-bridge-menu-test-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();
    let cfg_path = dir.join("config.json");
    let tasks_path = dir.join("tasks.json");
    std::fs::write(
        &tasks_path,
        serde_json::to_string(&json!({
            "tasks": {
                "disk-free": { "tier": "read", "exec": ["echo", "disk-ok"], "timeoutMs": 3000 },
                "disk-check": { "tier": "read", "exec": ["echo", "check-ok"], "timeoutMs": 3000 },
                "google-chrome": { "description": "Google Chrome", "tier": "write", "exec": ["echo", "chrome-ok"], "timeoutMs": 3000 }
            }
        }))
        .unwrap(),
    )
    .unwrap();

    const PEER: u32 = 0x20edcf8f;
    let clock: u64 = 1_700_000_005_000;
    let inbox: Arc<Mutex<Vec<MeshMessage>>> = Arc::new(Mutex::new(Vec::new()));
    let replies: Arc<Mutex<Vec<Value>>> = Arc::new(Mutex::new(Vec::new()));

    let radio_url = {
        let inbox = inbox.clone();
        let replies = replies.clone();
        spawn_http_mock(move |method, path, _auth, body| {
            if method == "GET" && path == "/api/v1/mesh/state" {
                let msgs = inbox.lock().unwrap().clone();
                return (200, json!({ "activeProtocol": 1, "revision": msgs.len(), "peers": [], "messages": msgs }));
            }
            if method == "POST" && path == "/api/v1/mesh/send" {
                let parsed: Value = serde_json::from_str(body).unwrap_or(Value::Null);
                replies.lock().unwrap().push(parsed);
                return (200, json!({ "ok": true }));
            }
            (404, json!({ "error": "not found" }))
        })
        .await
    };

    let mut cfg = Config::default().normalize();
    cfg.radio.base_url = radio_url;
    cfg.modc.enabled = false;
    cfg.omarchy.tasks_file = tasks_path.to_string_lossy().into_owned();
    cfg.state_file = dir.join("state.json").to_string_lossy().into_owned();
    cfg.audit_log_file = dir.join("audit.jsonl").to_string_lossy().into_owned();
    commit_paired_peer(
        &mut cfg,
        &PairingCandidate { node_id: PEER, node_id_hex: "!20edcf8f".into(), sender: "T-Deck".into(), protocol: 1, pki: true, rssi: -60.0, snr: 10.0, hops: 0 },
        Some("T-Deck"),
        PeerRole::Owner,
        Some("home-admin"),
        true,
        AuthMode::PkiTrusted,
    );
    save_secure_json(&cfg_path, &cfg).unwrap();

    let radio: Arc<dyn RadioAdapter> = Arc::new(OffGridHttpAdapter::new(&cfg.radio).unwrap());
    let handlers: Vec<Box<dyn Handler>> = vec![Box::new(OmarchyHandler::with_shared(
        std::sync::Arc::new(std::sync::RwLock::new(cfg.omarchy.clone())),
        true,
    ))];
    let mut daemon = BridgeDaemon::new(cfg.clone(), Some(cfg_path.clone()), radio, handlers);
    assert_eq!(daemon.poll_once(clock).await.unwrap(), 0);

    // 1. "?" returns numbered menu (1:status 2:disk-check 3:disk-free 4:google-chrome ...)
    // 2. "4" executes slot #4 (google-chrome) directly with zero OTP!
    // 3. "chrome" fuzzy-matches google-chrome uniquely!
    // 4. "disk" is ambiguous -> "Did you mean: 1:disk-check 2:disk-free?" -> replying "2" runs disk-free!
    {
        let mut q = inbox.lock().unwrap();
        q.push(MeshMessage { seq_id: 2, protocol: 1, is_channel: false, peer_node_id: PEER, pki: true, text: "?".into(), ..Default::default() });
        q.push(MeshMessage { seq_id: 3, protocol: 1, is_channel: false, peer_node_id: PEER, pki: true, text: "4".into(), ..Default::default() });
        q.push(MeshMessage { seq_id: 4, protocol: 1, is_channel: false, peer_node_id: PEER, pki: true, text: "chrome".into(), ..Default::default() });
        q.push(MeshMessage { seq_id: 5, protocol: 1, is_channel: false, peer_node_id: PEER, pki: true, text: "disk".into(), ..Default::default() });
        q.push(MeshMessage { seq_id: 6, protocol: 1, is_channel: false, peer_node_id: PEER, pki: true, text: "2".into(), ..Default::default() });
    }
    daemon.poll_once(clock).await.unwrap();
    {
        let sent = replies.lock().unwrap();
        assert_eq!(sent.len(), 5);
        assert!(sent[0]["text"].as_str().unwrap().contains("1:status 2:disk-check 3:disk-free 4:google-chrome"));
        assert!(sent[1]["text"].as_str().unwrap().contains("OK(google-chrome): chrome-ok"));
        assert!(sent[2]["text"].as_str().unwrap().contains("OK(google-chrome): chrome-ok"));
        assert!(sent[3]["text"].as_str().unwrap().contains("Did you mean: 1:disk-check 2:disk-free"));
        assert!(sent[4]["text"].as_str().unwrap().contains("OK(disk-free): disk-ok"));
    }

    let _ = std::fs::remove_dir_all(&dir);
}
