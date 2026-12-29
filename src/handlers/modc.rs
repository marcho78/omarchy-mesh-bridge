use crate::formatter::{fmt_bytes_gib, fmt_uptime};
use crate::handlers::{ActionPlan, CommandTier, Handler};
use crate::modc_client::ModcClient;
use anyhow::Result;
use serde_json::{json, Value};

fn is_safe_id(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 64
        && s.bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
}

pub struct ModcHandler {
    client: ModcClient,
}

impl ModcHandler {
    pub fn new(client: ModcClient) -> Self {
        Self { client }
    }
}

impl Handler for ModcHandler {
    fn name(&self) -> &'static str {
        "modc"
    }

    fn resolve(&self, verb: &str, args: &[String]) -> Option<ActionPlan> {
        let client = self.client.clone();
        match verb {
            "status" => Some(ActionPlan {
                handler_name: "modc",
                tier: CommandTier::Read,
                capability: "modc:read",
                target: None,
                summary: "MODC system status".into(),
                run: Box::new(move || Box::pin(run_status(client))),
            }),
            "apps" => Some(ActionPlan {
                handler_name: "modc",
                tier: CommandTier::Read,
                capability: "modc:read",
                target: None,
                summary: "list MODC apps".into(),
                run: Box::new(move || Box::pin(run_apps(client))),
            }),
            "app" => {
                let action = args.first().map(|s| s.to_ascii_lowercase()).unwrap_or_default();
                let app_id = args.get(1).cloned().unwrap_or_default();
                if !matches!(action.as_str(), "start" | "stop" | "restart") || !is_safe_id(&app_id) {
                    return Some(ActionPlan {
                        handler_name: "modc",
                        tier: CommandTier::Read,
                        capability: "modc:read",
                        target: None,
                        summary: "app usage".into(),
                        run: Box::new(|| Box::pin(async { Ok("Usage: app start|stop|restart <appId>".into()) })),
                    });
                }
                let summary = format!("app {} {}", action, app_id);
                let proc_name = format!("apps.{}", action);
                let target_id = app_id.clone();
                Some(ActionPlan {
                    handler_name: "modc",
                    tier: CommandTier::Write,
                    capability: "modc:apps",
                    target: Some(target_id),
                    summary,
                    run: Box::new(move || {
                        Box::pin(async move {
                            client.mutate(&proc_name, json!({ "appId": app_id }), false).await?;
                            Ok(format!("OK: app {} {} requested", app_id, action))
                        })
                    }),
                })
            }
            "vms" | "machines" => Some(ActionPlan {
                handler_name: "modc",
                tier: CommandTier::Read,
                capability: "modc:read",
                target: None,
                summary: "list MODC VMs".into(),
                run: Box::new(move || Box::pin(run_machines(client))),
            }),
            "vm" => {
                let action = args.first().map(|s| s.to_ascii_lowercase()).unwrap_or_default();
                let vm_id = args.get(1).cloned().unwrap_or_default();
                if !matches!(action.as_str(), "start" | "stop" | "restart") || !is_safe_id(&vm_id) {
                    return Some(ActionPlan {
                        handler_name: "modc",
                        tier: CommandTier::Read,
                        capability: "modc:read",
                        target: None,
                        summary: "vm usage".into(),
                        run: Box::new(|| Box::pin(async { Ok("Usage: vm start|stop|restart <id>".into()) })),
                    });
                }
                let summary = format!("vm {} {}", action, vm_id);
                let proc_name = format!("machines.{}", action);
                let target_id = vm_id.clone();
                Some(ActionPlan {
                    handler_name: "modc",
                    tier: CommandTier::Write,
                    capability: "modc:vms",
                    target: Some(target_id),
                    summary,
                    run: Box::new(move || {
                        Box::pin(async move {
                            client.mutate(&proc_name, json!({ "id": vm_id }), false).await?;
                            Ok(format!("OK: vm {} {} requested", vm_id, action))
                        })
                    }),
                })
            }
            "storage" | "pool" | "pools" => Some(ActionPlan {
                handler_name: "modc",
                tier: CommandTier::Read,
                capability: "modc:read",
                target: None,
                summary: "MODC storage pools".into(),
                run: Box::new(move || Box::pin(run_storage(client))),
            }),
            "backups" => Some(ActionPlan {
                handler_name: "modc",
                tier: CommandTier::Read,
                capability: "modc:read",
                target: None,
                summary: "MODC backup status".into(),
                run: Box::new(move || Box::pin(run_backups(client))),
            }),
            "backup" => {
                let sub = args.first().map(|s| s.to_ascii_lowercase()).unwrap_or_default();
                if sub != "run" {
                    return Some(ActionPlan {
                        handler_name: "modc",
                        tier: CommandTier::Read,
                        capability: "modc:read",
                        target: None,
                        summary: "backup usage".into(),
                        run: Box::new(|| Box::pin(async { Ok("Usage: backups | backup run".into()) })),
                    });
                }
                Some(ActionPlan {
                    handler_name: "modc",
                    tier: CommandTier::Write,
                    capability: "modc:backups",
                    target: None,
                    summary: "trigger MODC backup".into(),
                    run: Box::new(move || {
                        Box::pin(async move {
                            client.mutate("backups.runNow", json!({}), false).await?;
                            Ok("OK: MODC backup started".into())
                        })
                    }),
                })
            }
            "swarm" => Some(ActionPlan {
                handler_name: "modc",
                tier: CommandTier::Read,
                capability: "modc:read",
                target: None,
                summary: "list joined Omarchy computers".into(),
                run: Box::new(move || Box::pin(run_swarm(client))),
            }),
            "theme" => {
                let slug = args.first().cloned().unwrap_or_default();
                if slug.is_empty() {
                    return Some(ActionPlan {
                        handler_name: "modc",
                        tier: CommandTier::Read,
                        capability: "modc:read",
                        target: None,
                        summary: "list Omarchy themes".into(),
                        run: Box::new(move || Box::pin(run_themes_list(client))),
                    });
                }
                if !is_safe_id(&slug) {
                    return Some(ActionPlan {
                        handler_name: "modc",
                        tier: CommandTier::Read,
                        capability: "modc:read",
                        target: None,
                        summary: "invalid theme slug".into(),
                        run: Box::new(|| Box::pin(async { Ok("ERR: invalid theme slug".into()) })),
                    });
                }
                let summary = format!("set Omarchy theme {}", slug);
                let target_slug = slug.clone();
                Some(ActionPlan {
                    handler_name: "modc",
                    tier: CommandTier::Write,
                    capability: "modc:theme",
                    target: Some(target_slug),
                    summary,
                    run: Box::new(move || {
                        Box::pin(async move {
                            client.mutate("omarchy.setTheme", json!({ "slug": slug }), false).await?;
                            Ok(format!("OK: theme set to {}", slug))
                        })
                    }),
                })
            }
            "approve" | "reject" => {
                let action_id = args.first().cloned().unwrap_or_default();
                if !is_safe_id(&action_id) {
                    let v = verb.to_string();
                    return Some(ActionPlan {
                        handler_name: "modc",
                        tier: CommandTier::Read,
                        capability: "modc:read",
                        target: None,
                        summary: "approval usage".into(),
                        run: Box::new(move || Box::pin(async move { Ok(format!("Usage: {} <actionId>", v)) })),
                    });
                }
                let verb_owned = verb.to_string();
                let proc_name = format!("assistant.{}", verb_owned);
                let summary = format!("{} {}", proc_name, action_id);
                let target_id = action_id.clone();
                Some(ActionPlan {
                    handler_name: "modc",
                    tier: CommandTier::Write,
                    capability: "modc:assistant",
                    target: Some(target_id),
                    summary,
                    run: Box::new(move || {
                        Box::pin(async move {
                            client.mutate(&proc_name, json!({ "id": action_id }), false).await?;
                            let past = if verb_owned == "approve" { "approved" } else { "rejected" };
                            Ok(format!("OK: assistant action {} {}", action_id, past))
                        })
                    }),
                })
            }
            _ => None,
        }
    }
}

async fn run_status(modc: ModcClient) -> Result<String> {
    let ver = modc.ping().await.ok();
    let stats = modc.query("system.stats", None, false).await?;
    let ver_str = ver
        .as_ref()
        .and_then(|v| v.get("version"))
        .and_then(Value::as_str)
        .unwrap_or("OK");

    let mut parts = vec![format!("MODC {}", ver_str)];
    if let Some(up) = stats.get("uptime").and_then(Value::as_u64) {
        parts.push(format!("up {}", fmt_uptime(up)));
    }
    if let Some(cpu) = stats
        .pointer("/cpu/percent")
        .or_else(|| stats.pointer("/cpu/usage"))
        .or_else(|| stats.get("cpu"))
        .and_then(Value::as_f64)
    {
        parts.push(format!("CPU {}%", cpu.round() as i64));
    }
    if let (Some(used), Some(total)) = (
        stats.pointer("/memory/used").and_then(Value::as_f64),
        stats.pointer("/memory/total").and_then(Value::as_f64),
    ) {
        parts.push(format!("RAM {}/{}", fmt_bytes_gib(used), fmt_bytes_gib(total)));
    }
    if let Some(temp) = stats
        .pointer("/temp/celsius")
        .or_else(|| stats.pointer("/temp/main"))
        .or_else(|| stats.get("temp"))
        .and_then(Value::as_f64)
    {
        parts.push(format!("{}C", temp.round() as i64));
    }
    Ok(parts.join(" · "))
}

fn array_field<'a>(v: &'a Value, key: &str) -> &'a [Value] {
    v.as_array()
        .or_else(|| v.get(key).and_then(Value::as_array))
        .map(Vec::as_slice)
        .unwrap_or(&[])
}

async fn run_apps(modc: ModcClient) -> Result<String> {
    let res = modc.query("apps.list", None, false).await?;
    let installed: Vec<&Value> = array_field(&res, "apps")
        .iter()
        .filter(|a| a.get("installed").and_then(Value::as_bool).unwrap_or(true))
        .collect();
    if installed.is_empty() {
        return Ok("Apps: none installed".into());
    }
    let running: Vec<&Value> = installed
        .iter()
        .copied()
        .filter(|a| {
            a.get("status").and_then(Value::as_str) == Some("running")
                || a.get("running").and_then(Value::as_bool) == Some(true)
        })
        .collect();
    let pick = if !running.is_empty() { &running } else { &installed };
    let names: Vec<&str> = pick
        .iter()
        .take(8)
        .filter_map(|a| a.get("id").or_else(|| a.get("name")).and_then(Value::as_str))
        .collect();
    Ok(format!("Apps {}/{} up: {}", running.len(), installed.len(), names.join(", ")))
}

async fn run_machines(modc: ModcClient) -> Result<String> {
    let res = modc.query("machines.list", None, false).await?;
    let list = array_field(&res, "machines");
    if list.is_empty() {
        return Ok("VMs: none".into());
    }
    let items: Vec<String> = list
        .iter()
        .take(6)
        .map(|m| {
            let name = m.get("name").or_else(|| m.get("id")).and_then(Value::as_str).unwrap_or("?");
            let state = m.get("state").or_else(|| m.get("status")).and_then(Value::as_str).unwrap_or("?");
            format!("{}({})", name, state)
        })
        .collect();
    Ok(format!("VMs: {}", items.join(", ")))
}

async fn run_storage(modc: ModcClient) -> Result<String> {
    if let Ok(pools) = modc.query("storage.pools", None, false).await {
        let list = array_field(&pools, "pools");
        if !list.is_empty() {
            let items: Vec<String> = list
                .iter()
                .take(4)
                .map(|p| {
                    let name = p.get("name").or_else(|| p.get("id")).and_then(Value::as_str).unwrap_or("pool");
                    let health = p.get("health").or_else(|| p.get("state")).and_then(Value::as_str).unwrap_or("OK");
                    format!("{}({})", name, health)
                })
                .collect();
            return Ok(format!("Pools: {}", items.join(", ")));
        }
    }
    if let Ok(st) = modc.query("storage.status", None, false).await {
        let state = st.get("state").or_else(|| st.get("status")).and_then(Value::as_str).unwrap_or("OK");
        return Ok(format!("Storage: {}", state));
    }
    Ok("Storage: no pools".into())
}

async fn run_backups(modc: ModcClient) -> Result<String> {
    let st = modc.query("backups.status", None, false).await?;
    let state = st
        .get("state")
        .or_else(|| st.get("status"))
        .and_then(Value::as_str)
        .unwrap_or_else(|| {
            if st.get("enabled").and_then(Value::as_bool) == Some(true) {
                "enabled"
            } else {
                "off"
            }
        });
    let last = st
        .get("lastRunAt")
        .or_else(|| st.get("lastSnapshotAt"))
        .and_then(Value::as_str)
        .unwrap_or("");
    if last.is_empty() {
        Ok(format!("Backups: {}", state))
    } else {
        Ok(format!("Backups: {} · last {}", state, &last[..last.len().min(16)]))
    }
}

async fn run_swarm(modc: ModcClient) -> Result<String> {
    let res = modc.query("swarm.list", None, false).await?;
    let list = array_field(&res, "agents");
    if list.is_empty() {
        return Ok("Swarm: no joined computers".into());
    }
    let items: Vec<String> = list
        .iter()
        .take(6)
        .map(|a| {
            let name = a
                .get("name")
                .or_else(|| a.get("hostname"))
                .or_else(|| a.get("id"))
                .and_then(Value::as_str)
                .unwrap_or("node");
            let on = if a.get("online").and_then(Value::as_bool) == Some(true) { "on" } else { "off" };
            format!("{}({})", name, on)
        })
        .collect();
    Ok(format!("Swarm: {}", items.join(", ")))
}

async fn run_themes_list(modc: ModcClient) -> Result<String> {
    let res = modc.query("omarchy.themes", None, false).await?;
    let list = array_field(&res, "themes");
    let names: Vec<&str> = list
        .iter()
        .take(8)
        .filter_map(|t| {
            t.as_str()
                .or_else(|| t.get("slug").and_then(Value::as_str))
                .or_else(|| t.get("name").and_then(Value::as_str))
        })
        .collect();
    if names.is_empty() {
        Ok("No themes reported".into())
    } else {
        Ok(format!("Themes: {}", names.join(", ")))
    }
}
