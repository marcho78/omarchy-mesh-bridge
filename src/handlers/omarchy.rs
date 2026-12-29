use crate::apps::{discover_hyprland_signature, is_safe_desktop_id};
use crate::config::{expand_home, is_safe_task_name, load_tasks_file, OmarchyConfig};
use crate::formatter::fmt_uptime;
use crate::handlers::{ActionPlan, CommandTier, Handler};
use anyhow::{bail, Result};
use std::fs;
use std::path::PathBuf;
use std::time::Duration;
use tokio::process::Command;

fn read_hostname() -> String {
    fs::read_to_string("/etc/hostname")
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "omarchy".into())
}

fn read_uptime_and_load() -> (u64, String) {
    let up = fs::read_to_string("/proc/uptime")
        .ok()
        .and_then(|s| s.split_whitespace().next()?.parse::<f64>().ok())
        .map(|v| v as u64)
        .unwrap_or(0);
    let load = fs::read_to_string("/proc/loadavg")
        .ok()
        .and_then(|s| s.split_whitespace().next().map(str::to_string))
        .unwrap_or_else(|| "?".into());
    (up, load)
}

async fn run_exec_no_shell(argv: Vec<String>, timeout_ms: u64) -> Result<String> {
    if argv.is_empty() {
        bail!("Empty exec vector");
    }
    let mut cmd = Command::new(&argv[0]);
    if argv.len() > 1 {
        cmd.args(&argv[1..]);
    }
    let output = tokio::time::timeout(Duration::from_millis(timeout_ms.clamp(1000, 30_000)), cmd.output())
        .await
        .map_err(|_| anyhow::anyhow!("task timed out"))??;

    let stdout = String::from_utf8_lossy(&output.stdout);
    let stderr = String::from_utf8_lossy(&output.stderr);
    if !output.status.success() {
        let msg = stderr.trim();
        bail!("{}", if msg.is_empty() { "command exited non-zero" } else { msg });
    }
    let text = if !stdout.trim().is_empty() {
        stdout.split_whitespace().collect::<Vec<_>>().join(" ")
    } else if !stderr.trim().is_empty() {
        stderr.split_whitespace().collect::<Vec<_>>().join(" ")
    } else {
        "done".into()
    };
    Ok(text)
}

/// Launch a validated XDG desktop application onto the active Hyprland/Wayland session with zero shell interpolation.
async fn launch_desktop_app(desktop_id: String) -> Result<String> {
    if !is_safe_desktop_id(&desktop_id) {
        bail!("invalid desktop application ID");
    }
    if let Some(sig) = discover_hyprland_signature() {
        let mut cmd = Command::new("hyprctl");
        cmd.env("HYPRLAND_INSTANCE_SIGNATURE", &sig);
        cmd.args(["dispatch", "exec", &format!("gtk-launch {}", desktop_id)]);
        if let Ok(Ok(out)) = tokio::time::timeout(Duration::from_secs(5), cmd.output()).await {
            if out.status.success() {
                return Ok(format!("launched {} on Hyprland", desktop_id));
            }
        }
    }
    run_exec_no_shell(vec!["gtk-launch".into(), desktop_id.clone()], 8_000).await?;
    Ok(format!("launched {}", desktop_id))
}

pub struct OmarchyHandler {
    cfg: OmarchyConfig,
    tasks_path: PathBuf,
}

impl OmarchyHandler {
    pub fn new(cfg: OmarchyConfig) -> Self {
        let tasks_path = expand_home(&cfg.tasks_file);
        Self { cfg, tasks_path }
    }

    fn resolve_run_task(&self, raw_name: &str) -> ActionPlan {
        let name = raw_name.trim().to_ascii_lowercase();
        if !is_safe_task_name(&name) {
            return ActionPlan {
                handler_name: "omarchy",
                tier: CommandTier::Read,
                capability: "tasks:list",
                target: None,
                summary: "invalid task name".into(),
                run: Box::new(|| Box::pin(async { Ok("ERR: invalid task name".into()) })),
            };
        }
        let tasks = load_tasks_file(&self.tasks_path).tasks;
        let Some(def) = tasks.get(&name).cloned() else {
            return ActionPlan {
                handler_name: "omarchy",
                tier: CommandTier::Read,
                capability: "tasks:list",
                target: None,
                summary: "unknown task".into(),
                run: Box::new(move || Box::pin(async move { Ok(format!("ERR: unknown task '{}'", name)) })),
            };
        };

        let tier = if def.tier.eq_ignore_ascii_case("read") {
            CommandTier::Read
        } else {
            CommandTier::Write
        };
        let summary = format!("run {}", name);
        let target_name = name.clone();

        if def.kind.eq_ignore_ascii_case("desktop-app") {
            let desktop_id = def.desktop_id.unwrap_or_default();
            if !is_safe_desktop_id(&desktop_id) {
                return ActionPlan {
                    handler_name: "omarchy",
                    tier: CommandTier::Read,
                    capability: "tasks:list",
                    target: None,
                    summary: "invalid desktop app id".into(),
                    run: Box::new(move || {
                        Box::pin(async move { Ok(format!("ERR: task '{}' has invalid desktopId", name)) })
                    }),
                };
            }
            return ActionPlan {
                handler_name: "omarchy",
                tier,
                capability: "tasks:run",
                target: Some(target_name),
                summary,
                run: Box::new(move || {
                    Box::pin(async move {
                        let out = launch_desktop_app(desktop_id).await?;
                        Ok(format!("OK({}): {}", name, out))
                    })
                }),
            };
        }

        if def.exec.is_empty() {
            return ActionPlan {
                handler_name: "omarchy",
                tier: CommandTier::Read,
                capability: "tasks:list",
                target: None,
                summary: "invalid task exec".into(),
                run: Box::new(move || Box::pin(async move { Ok(format!("ERR: task '{}' has empty exec", name)) })),
            };
        }

        ActionPlan {
            handler_name: "omarchy",
            tier,
            capability: "tasks:run",
            target: Some(target_name),
            summary,
            run: Box::new(move || {
                Box::pin(async move {
                    let out = run_exec_no_shell(def.exec, def.timeout_ms).await?;
                    Ok(format!("OK({}): {}", name, out))
                })
            }),
        }
    }
}

impl Handler for OmarchyHandler {
    fn name(&self) -> &'static str {
        "omarchy"
    }

    fn resolve(&self, verb: &str, args: &[String]) -> Option<ActionPlan> {
        // Convenient LoRa shorthand: "<totp> run <taskName>" or "<totp> tasks"
        if verb == "run" {
            let name = args.first().map(String::as_str).unwrap_or("");
            return Some(self.resolve_run_task(name));
        }
        if verb == "tasks" {
            let path = self.tasks_path.clone();
            return Some(ActionPlan {
                handler_name: "omarchy",
                tier: CommandTier::Read,
                capability: "tasks:list",
                target: None,
                summary: "list allowlisted tasks".into(),
                run: Box::new(move || {
                    Box::pin(async move {
                        let names: Vec<String> = load_tasks_file(&path).tasks.into_keys().collect();
                        if names.is_empty() {
                            Ok("Tasks: none registered in tasks.json".into())
                        } else {
                            Ok(format!("Tasks: {}", names.join(", ")))
                        }
                    })
                }),
            });
        }
        if verb != "omarchy" {
            return None;
        }

        let sub = args.first().map(|s| s.to_ascii_lowercase()).unwrap_or_default();
        match sub.as_str() {
            "" | "session" | "status" => Some(ActionPlan {
                handler_name: "omarchy",
                tier: CommandTier::Read,
                capability: "omarchy:read",
                target: None,
                summary: "Omarchy host session status".into(),
                run: Box::new(|| {
                    Box::pin(async {
                        let (up, load) = read_uptime_and_load();
                        Ok(format!("Omarchy {} · up {} · load {}", read_hostname(), fmt_uptime(up), load))
                    })
                }),
            }),
            "lock" => {
                if !self.cfg.allow_lock {
                    return Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Read,
                        capability: "omarchy:read",
                        target: None,
                        summary: "lock disabled".into(),
                        run: Box::new(|| Box::pin(async { Ok("ERR: omarchy lock disabled in config".into()) })),
                    });
                }
                Some(ActionPlan {
                    handler_name: "omarchy",
                    tier: CommandTier::Write,
                    capability: "omarchy:lock",
                    target: None,
                    summary: "lock Omarchy session".into(),
                    run: Box::new(|| {
                        Box::pin(async {
                            run_exec_no_shell(vec!["loginctl".into(), "lock-session".into()], 5000).await?;
                            Ok(format!("OK: locked {}", read_hostname()))
                        })
                    }),
                })
            }
            "notify" => {
                if !self.cfg.allow_notify {
                    return Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Read,
                        capability: "omarchy:read",
                        target: None,
                        summary: "notify disabled".into(),
                        run: Box::new(|| Box::pin(async { Ok("ERR: omarchy notify disabled in config".into()) })),
                    });
                }
                let msg = args.get(1..).map(|s| s.join(" ")).unwrap_or_default().trim().to_string();
                if msg.is_empty() {
                    return Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Read,
                        capability: "omarchy:read",
                        target: None,
                        summary: "notify usage".into(),
                        run: Box::new(|| Box::pin(async { Ok("Usage: omarchy notify <message>".into()) })),
                    });
                }
                let clipped: String = msg.chars().take(140).collect();
                Some(ActionPlan {
                    handler_name: "omarchy",
                    tier: CommandTier::Write,
                    capability: "omarchy:notify",
                    target: None,
                    summary: "send Omarchy desktop notification".into(),
                    run: Box::new(move || {
                        Box::pin(async move {
                            run_exec_no_shell(
                                vec![
                                    "notify-send".into(),
                                    "-a".into(),
                                    "Omarchy Mesh Bridge".into(),
                                    "Off-Grid LoRa".into(),
                                    clipped,
                                ],
                                5000,
                            )
                            .await?;
                            Ok("OK: notification delivered".into())
                        })
                    }),
                })
            }
            "tasks" => {
                let path = self.tasks_path.clone();
                Some(ActionPlan {
                    handler_name: "omarchy",
                    tier: CommandTier::Read,
                    capability: "tasks:list",
                    target: None,
                    summary: "list allowlisted Omarchy tasks".into(),
                    run: Box::new(move || {
                        Box::pin(async move {
                            let names: Vec<String> = load_tasks_file(&path).tasks.into_keys().collect();
                            if names.is_empty() {
                                Ok("Tasks: none registered in tasks.json".into())
                            } else {
                                Ok(format!("Tasks: {}", names.join(", ")))
                            }
                        })
                    }),
                })
            }
            "run" => {
                let name = args.get(1).map(String::as_str).unwrap_or("");
                Some(self.resolve_run_task(name))
            }
            _ => Some(ActionPlan {
                handler_name: "omarchy",
                tier: CommandTier::Read,
                capability: "omarchy:read",
                target: None,
                summary: "omarchy usage".into(),
                run: Box::new(|| {
                    Box::pin(async { Ok("Usage: omarchy session|lock|notify <msg>|tasks|run <task>".into()) })
                }),
            }),
        }
    }
}
