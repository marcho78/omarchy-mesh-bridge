use crate::config::{expand_home, OmarchyConfig};
use crate::formatter::fmt_uptime;
use crate::handlers::{ActionPlan, CommandTier, Handler};
use anyhow::{bail, Result};
use serde::Deserialize;
use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;
use std::time::Duration;
use tokio::process::Command;

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
struct TasksFile {
    #[serde(default)]
    tasks: HashMap<String, TaskDef>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
struct TaskDef {
    #[serde(default)]
    tier: Option<String>,
    exec: Vec<String>,
    #[serde(default = "default_timeout")]
    timeout_ms: u64,
}

fn default_timeout() -> u64 {
    10_000
}

fn is_safe_task_name(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 48
        && name.as_bytes()[0].is_ascii_alphanumeric()
        && name
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || matches!(b, b'.' | b'_' | b'-'))
}

fn load_tasks(path: &PathBuf) -> HashMap<String, TaskDef> {
    let Ok(raw) = fs::read_to_string(path) else {
        return HashMap::new();
    };
    serde_json::from_str::<TasksFile>(&raw)
        .map(|f| f.tasks)
        .unwrap_or_default()
}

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

pub struct OmarchyHandler {
    cfg: OmarchyConfig,
    tasks_path: PathBuf,
}

impl OmarchyHandler {
    pub fn new(cfg: OmarchyConfig) -> Self {
        let tasks_path = expand_home(&cfg.tasks_file);
        Self { cfg, tasks_path }
    }
}

impl Handler for OmarchyHandler {
    fn name(&self) -> &'static str {
        "omarchy"
    }

    fn resolve(&self, verb: &str, args: &[String]) -> Option<ActionPlan> {
        if verb != "omarchy" {
            return None;
        }
        let sub = args.first().map(|s| s.to_ascii_lowercase()).unwrap_or_default();
        match sub.as_str() {
            "" | "session" | "status" => Some(ActionPlan {
                handler_name: "omarchy",
                tier: CommandTier::Read,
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
                        summary: "lock disabled".into(),
                        run: Box::new(|| Box::pin(async { Ok("ERR: omarchy lock disabled in config".into()) })),
                    });
                }
                Some(ActionPlan {
                    handler_name: "omarchy",
                    tier: CommandTier::Write,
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
                        summary: "notify disabled".into(),
                        run: Box::new(|| Box::pin(async { Ok("ERR: omarchy notify disabled in config".into()) })),
                    });
                }
                let msg = args.get(1..).map(|s| s.join(" ")).unwrap_or_default().trim().to_string();
                if msg.is_empty() {
                    return Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Read,
                        summary: "notify usage".into(),
                        run: Box::new(|| Box::pin(async { Ok("Usage: omarchy notify <message>".into()) })),
                    });
                }
                let clipped: String = msg.chars().take(140).collect();
                Some(ActionPlan {
                    handler_name: "omarchy",
                    tier: CommandTier::Write,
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
                    summary: "list allowlisted Omarchy tasks".into(),
                    run: Box::new(move || {
                        Box::pin(async move {
                            let mut names: Vec<String> = load_tasks(&path).into_keys().collect();
                            names.sort();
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
                let name = args.get(1).map(|s| s.trim().to_ascii_lowercase()).unwrap_or_default();
                if !is_safe_task_name(&name) {
                    return Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Read,
                        summary: "invalid task name".into(),
                        run: Box::new(|| Box::pin(async { Ok("ERR: invalid task name".into()) })),
                    });
                }
                let tasks = load_tasks(&self.tasks_path);
                let Some(def) = tasks.get(&name).cloned() else {
                    return Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Read,
                        summary: "unknown task".into(),
                        run: Box::new(move || Box::pin(async move { Ok(format!("ERR: unknown task '{}'", name)) })),
                    });
                };
                if def.exec.is_empty() {
                    return Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Read,
                        summary: "invalid task exec".into(),
                        run: Box::new(move || Box::pin(async move { Ok(format!("ERR: task '{}' has empty exec", name)) })),
                    });
                }
                let tier = if def.tier.as_deref() == Some("read") {
                    CommandTier::Read
                } else {
                    CommandTier::Write
                };
                let summary = format!("omarchy run {}", name);
                Some(ActionPlan {
                    handler_name: "omarchy",
                    tier,
                    summary,
                    run: Box::new(move || {
                        Box::pin(async move {
                            let out = run_exec_no_shell(def.exec, def.timeout_ms).await?;
                            Ok(format!("OK({}): {}", name, out))
                        })
                    }),
                })
            }
            _ => Some(ActionPlan {
                handler_name: "omarchy",
                tier: CommandTier::Read,
                summary: "omarchy usage".into(),
                run: Box::new(|| {
                    Box::pin(async { Ok("Usage: omarchy session|lock|notify <msg>|tasks|run <task>".into()) })
                }),
            }),
        }
    }
}
