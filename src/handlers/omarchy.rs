use crate::apps::{discover_hyprland_signature, is_safe_desktop_id};
use crate::config::{expand_home, is_safe_task_name, load_tasks_file, OmarchyConfig};
use crate::formatter::fmt_uptime;
use crate::handlers::{ActionPlan, CommandTier, Handler};
use anyhow::{bail, Result};
use std::fs;
use std::path::PathBuf;
use std::process::Stdio;
use std::sync::{Arc, RwLock};
use std::time::Duration;
use tokio::process::Command;

fn is_safe_slug(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 64
        && s.bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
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

fn configure_omarchy_env(cmd: &mut Command) {
    if std::env::var_os("OMARCHY_PATH").is_none() {
        cmd.env("OMARCHY_PATH", "/usr/share/omarchy");
    }
    let cur_path = std::env::var("PATH").unwrap_or_else(|_| "/usr/local/bin:/usr/bin".into());
    if !cur_path.contains("/usr/share/omarchy/bin") {
        cmd.env("PATH", format!("/usr/share/omarchy/bin:{}", cur_path));
    }
    if let Some(sig) = discover_hyprland_signature() {
        cmd.env("HYPRLAND_INSTANCE_SIGNATURE", sig);
    }
}

async fn run_exec_no_shell(argv: Vec<String>, timeout_ms: u64) -> Result<String> {
    if argv.is_empty() {
        bail!("Empty exec vector");
    }
    let mut cmd = Command::new(&argv[0]);
    if argv.len() > 1 {
        cmd.args(&argv[1..]);
    }
    configure_omarchy_env(&mut cmd);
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

async fn run_omarchy_status() -> Result<String> {
    let (up, load) = read_uptime_and_load();
    let mut parts = vec![format!("Omarchy {}", read_hostname()), format!("up {}", fmt_uptime(up)), format!("load {}", load)];
    if let Ok(batt) = run_exec_no_shell(vec!["omarchy".into(), "battery".into(), "status".into()], 3000).await {
        if !batt.is_empty() && batt != "done" {
            parts.push(format!("bat {}", batt));
        }
    }
    if let Ok(theme) = run_exec_no_shell(vec!["omarchy".into(), "theme".into(), "current".into()], 3000).await {
        if !theme.is_empty() && theme != "done" {
            parts.push(format!("theme {}", theme));
        }
    }
    Ok(parts.join(" · "))
}

/// Launch a validated XDG desktop application detached onto the active Omarchy/Wayland session
/// with zero shell interpolation and without blocking on GUI child stdio pipes.
async fn launch_desktop_app(desktop_id: String) -> Result<String> {
    if !is_safe_desktop_id(&desktop_id) {
        bail!("invalid desktop application ID");
    }
    let desktop_entry = if desktop_id.ends_with(".desktop") {
        desktop_id.clone()
    } else {
        format!("{}.desktop", desktop_id)
    };

    // 1. Preferred on Omarchy/UWSM: launch as an independent systemd user service in app.slice
    //    (exits immediately with real status code; never blocks on GUI stdout or traps app in bridge cgroup).
    let mut uwsm = Command::new("uwsm-app");
    uwsm.args(["-t", "service", "--", &desktop_entry])
        .stdin(Stdio::null());
    configure_omarchy_env(&mut uwsm);
    match tokio::time::timeout(Duration::from_secs(5), uwsm.output()).await {
        Ok(Ok(out)) if out.status.success() => {
            return Ok(format!("launched {}", desktop_id));
        }
        Ok(Ok(out)) => {
            let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
            if err.contains("Desktop entry not found") {
                bail!("desktop app '{}' not found", desktop_id);
            }
        }
        _ => {}
    }

    // 2. Portable detached fallback for non-UWSM hosts: spawn gtk-launch with null stdio so we
    //    never hang waiting for a long-lived GUI window to close stdout/stderr.
    let mut gtk = Command::new("gtk-launch");
    gtk.arg(&desktop_id)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    configure_omarchy_env(&mut gtk);
    let mut child = gtk
        .spawn()
        .map_err(|e| anyhow::anyhow!("failed to launch {}: {}", desktop_id, e))?;
    tokio::time::sleep(Duration::from_millis(150)).await;
    if let Ok(Some(status)) = child.try_wait() {
        if !status.success() {
            bail!("gtk-launch {} exited with status {}", desktop_id, status);
        }
    }
    Ok(format!("launched {}", desktop_id))
}

pub struct OmarchyHandler {
    cfg: Arc<RwLock<OmarchyConfig>>,
    standalone_status: bool,
}

impl OmarchyHandler {
    pub fn new(cfg: OmarchyConfig) -> Self {
        Self::with_shared(Arc::new(RwLock::new(cfg)), false)
    }

    pub fn with_shared(cfg: Arc<RwLock<OmarchyConfig>>, standalone_status: bool) -> Self {
        Self { cfg, standalone_status }
    }

    fn snapshot(&self) -> OmarchyConfig {
        self.cfg.read().map(|g| g.clone()).unwrap_or_default()
    }

    fn tasks_path(&self) -> PathBuf {
        expand_home(&self.snapshot().tasks_file)
    }

    /// Resolve a user-provided task or app query against the allowlisted tasks.json:
    ///   1. Exact lowercase task key (e.g. "omacalc", "omarchy-browser", "uptime")
    ///   2. Exact lowercase desktopId for desktop-app tasks
    ///   3. Case-insensitive description match (e.g. "calculator" -> "omacalc", "browser" -> "omarchy-browser")
    ///   4. Unique suffix match after stripping "omarchy-" (e.g. "browser" -> "omarchy-browser")
    ///   5. Unique substring match (len >= 3) on key, desktopId, or description (e.g. "chrome" -> "google-chrome", "calc" -> "omacalc")
    fn find_allowlisted_task_key(&self, raw_query: &str) -> Option<String> {
        let q = raw_query.trim().to_ascii_lowercase();
        if q.is_empty() {
            return None;
        }
        let tasks = load_tasks_file(&self.tasks_path()).tasks;
        if tasks.contains_key(&q) {
            return Some(q);
        }
        let mut by_desktop: Vec<String> = Vec::new();
        let mut by_desc: Vec<String> = Vec::new();
        let mut by_suffix: Vec<String> = Vec::new();
        let mut by_contains: Vec<String> = Vec::new();
        for (key, def) in &tasks {
            let did_lc = def.desktop_id.as_deref().unwrap_or("").trim().to_ascii_lowercase();
            let desc_lc = def.description.trim().to_ascii_lowercase();
            if !did_lc.is_empty() && did_lc == q {
                by_desktop.push(key.clone());
            }
            if !desc_lc.is_empty() && desc_lc == q {
                by_desc.push(key.clone());
            }
            if let Some(rest) = key.strip_prefix("omarchy-") {
                if rest.eq_ignore_ascii_case(&q) {
                    by_suffix.push(key.clone());
                }
            }
            if q.len() >= 3
                && (key.contains(&q)
                    || (!did_lc.is_empty() && did_lc.contains(&q))
                    || (!desc_lc.is_empty() && desc_lc.contains(&q)))
            {
                by_contains.push(key.clone());
            }
        }
        if by_desktop.len() == 1 {
            return by_desktop.into_iter().next();
        }
        if by_desc.len() == 1 {
            return by_desc.into_iter().next();
        }
        if by_suffix.len() == 1 {
            return by_suffix.into_iter().next();
        }
        if by_contains.len() == 1 {
            return by_contains.into_iter().next();
        }
        None
    }

    fn resolve_open_app(&self, raw_query: &str) -> ActionPlan {
        let query = raw_query.trim().to_string();
        if query.is_empty() {
            let path = self.tasks_path();
            return ActionPlan {
                handler_name: "omarchy",
                tier: CommandTier::Read,
                capability: "tasks:list",
                target: None,
                summary: "open usage".into(),
                run: Box::new(move || {
                    Box::pin(async move {
                        let apps: Vec<String> = load_tasks_file(&path)
                            .tasks
                            .into_iter()
                            .filter(|(_, d)| d.kind.eq_ignore_ascii_case("desktop-app"))
                            .map(|(k, _)| k)
                            .collect();
                        if apps.is_empty() {
                            Ok("Usage: open <app> (add apps in Mesh Bridge Manager -> Commands & Apps)".into())
                        } else {
                            Ok(format!("Allowed apps: {} (send '<totp> open <app>')", apps.join(", ")))
                        }
                    })
                }),
            };
        }
        if let Some(key) = self.find_allowlisted_task_key(&query) {
            return self.resolve_run_task(&key);
        }
        ActionPlan {
            handler_name: "omarchy",
            tier: CommandTier::Read,
            capability: "tasks:list",
            target: None,
            summary: format!("app '{}' not allowlisted", query),
            run: Box::new(move || {
                Box::pin(async move {
                    Ok(format!(
                        "ERR: '{}' not allowlisted — enable it in Mesh Bridge Manager -> Commands & Apps",
                        query
                    ))
                })
            }),
        }
    }

    fn resolve_theme(&self, slug_arg: Option<&str>) -> ActionPlan {
        let cfg = self.snapshot();
        let slug = slug_arg.unwrap_or("").trim().to_string();
        if slug.is_empty() {
            return ActionPlan {
                handler_name: "omarchy",
                tier: CommandTier::Read,
                capability: "omarchy:read",
                target: None,
                summary: "list Omarchy themes".into(),
                run: Box::new(|| {
                    Box::pin(async {
                        let cur = run_exec_no_shell(vec!["omarchy".into(), "theme".into(), "current".into()], 3000)
                            .await
                            .unwrap_or_default();
                        let list = run_exec_no_shell(vec!["omarchy".into(), "theme".into(), "list".into()], 4000)
                            .await
                            .unwrap_or_default();
                        let clipped: String = list.chars().take(110).collect();
                        Ok(format!("Theme [{}]: {}", cur, clipped))
                    })
                }),
            };
        }
        if !cfg.allow_theme {
            return ActionPlan {
                handler_name: "omarchy",
                tier: CommandTier::Read,
                capability: "omarchy:read",
                target: None,
                summary: "theme disabled".into(),
                run: Box::new(|| Box::pin(async { Ok("ERR: omarchy theme changes disabled in settings".into()) })),
            };
        }
        if !is_safe_slug(&slug) {
            return ActionPlan {
                handler_name: "omarchy",
                tier: CommandTier::Read,
                capability: "omarchy:read",
                target: None,
                summary: "invalid theme name".into(),
                run: Box::new(|| Box::pin(async { Ok("ERR: invalid theme name".into()) })),
            };
        }
        let summary = format!("omarchy theme set {}", slug);
        let target = slug.clone();
        ActionPlan {
            handler_name: "omarchy",
            tier: CommandTier::Write,
            capability: "omarchy:theme",
            target: Some(target),
            summary,
            run: Box::new(move || {
                Box::pin(async move {
                    run_exec_no_shell(vec!["omarchy".into(), "theme".into(), "set".into(), slug.clone()], 15_000).await?;
                    Ok(format!("OK: Omarchy theme set to {}", slug))
                })
            }),
        }
    }

    fn resolve_run_task(&self, raw_name: &str) -> ActionPlan {
        let resolved = self
            .find_allowlisted_task_key(raw_name)
            .unwrap_or_else(|| raw_name.trim().to_ascii_lowercase());
        let name = resolved;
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
        let tasks = load_tasks_file(&self.tasks_path()).tasks;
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
        let cfg = self.snapshot();
        if !cfg.enabled {
            return None;
        }

        // When MODC is disabled (Omarchy-only host), answer top-level `status` and `theme` natively!
        if self.standalone_status && verb == "status" {
            return Some(ActionPlan {
                handler_name: "omarchy",
                tier: CommandTier::Read,
                capability: "omarchy:read",
                target: None,
                summary: "Omarchy host status".into(),
                run: Box::new(|| Box::pin(run_omarchy_status())),
            });
        }
        if self.standalone_status && verb == "theme" {
            return Some(self.resolve_theme(args.first().map(String::as_str)));
        }

        // Convenient LoRa shorthands:
        //   "<totp> open <app>"  -> launch allowlisted app (matches key, desktopId, or friendly name)
        //   "<totp> run <task>"  -> run allowlisted task or app
        //   "<totp> tasks"       -> list allowlisted tasks & apps
        if verb == "open" || verb == "launch" {
            let query = args.join(" ");
            return Some(self.resolve_open_app(&query));
        }
        if verb == "run" {
            let name = args.join(" ");
            return Some(self.resolve_run_task(&name));
        }
        if verb == "tasks" || (verb == "apps" && self.standalone_status) {
            let path = self.tasks_path();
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

        // Promote everyday desktop controls to top-level shorthands so users never have to memorize "omarchy ...".
        // (Destructive power actions stay behind explicit "omarchy sleep|reboot|shutdown" for safety.)
        let (sub, sub_args_owned): (String, Vec<String>) = if verb == "omarchy" {
            let s = args.first().map(|x| x.to_ascii_lowercase()).unwrap_or_default();
            let rest = args.get(1..).unwrap_or(&[]).to_vec();
            (s, rest)
        } else {
            match verb {
                "lock" | "notify" | "remind" | "reminder" | "mute" | "mic" | "nightlight" | "dnd"
                | "battery" | "idle" | "power-profile" | "powerprofile" | "session" => {
                    (verb.to_string(), args.to_vec())
                }
                "night" => ("nightlight".to_string(), args.to_vec()),
                "bat" => ("battery".to_string(), args.to_vec()),
                _ => {
                    // Bare task/app shorthand (e.g. "chrome", "calc", "uptime")
                    // Only matches entries explicitly allowlisted in tasks.json; never shadows built-in verbs.
                    if args.is_empty() {
                        if let Some(key) = self.find_allowlisted_task_key(verb) {
                            return Some(self.resolve_run_task(&key));
                        }
                    }
                    return None;
                }
            }
        };

        let mut normalized_args: Vec<String> = Vec::with_capacity(sub_args_owned.len() + 1);
        normalized_args.push(sub.clone());
        normalized_args.extend(sub_args_owned);
        let args = normalized_args.as_slice();
        match sub.as_str() {
            "" | "session" | "status" => Some(ActionPlan {
                handler_name: "omarchy",
                tier: CommandTier::Read,
                capability: "omarchy:read",
                target: None,
                summary: "Omarchy host session status".into(),
                run: Box::new(|| Box::pin(run_omarchy_status())),
            }),
            "battery" => Some(ActionPlan {
                handler_name: "omarchy",
                tier: CommandTier::Read,
                capability: "omarchy:read",
                target: None,
                summary: "Omarchy battery status".into(),
                run: Box::new(|| {
                    Box::pin(async {
                        let out = run_exec_no_shell(vec!["omarchy".into(), "battery".into(), "status".into()], 4000).await?;
                        Ok(format!("Battery: {}", out))
                    })
                }),
            }),
            "lock" => {
                if !cfg.allow_lock {
                    return Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Read,
                        capability: "omarchy:read",
                        target: None,
                        summary: "lock disabled".into(),
                        run: Box::new(|| Box::pin(async { Ok("ERR: omarchy lock disabled in settings".into()) })),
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
                if !cfg.allow_notify {
                    return Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Read,
                        capability: "omarchy:read",
                        target: None,
                        summary: "notify disabled".into(),
                        run: Box::new(|| Box::pin(async { Ok("ERR: omarchy notify disabled in settings".into()) })),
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
            "remind" | "reminder" => {
                let arg1 = args.get(1).map(|s| s.to_ascii_lowercase()).unwrap_or_default();
                if arg1.is_empty() || arg1 == "show" || arg1 == "list" {
                    return Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Read,
                        capability: "omarchy:read",
                        target: None,
                        summary: "show Omarchy reminders".into(),
                        run: Box::new(|| {
                            Box::pin(async {
                                let out = run_exec_no_shell(vec!["omarchy".into(), "reminder".into(), "show".into()], 4000).await?;
                                Ok(format!("Reminders: {}", out))
                            })
                        }),
                    });
                }
                if !cfg.allow_notify {
                    return Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Read,
                        capability: "omarchy:read",
                        target: None,
                        summary: "reminders disabled".into(),
                        run: Box::new(|| Box::pin(async { Ok("ERR: omarchy notify/reminders disabled in settings".into()) })),
                    });
                }
                if arg1 == "clear" {
                    return Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Write,
                        capability: "omarchy:notify",
                        target: None,
                        summary: "clear Omarchy reminders".into(),
                        run: Box::new(|| {
                            Box::pin(async {
                                run_exec_no_shell(vec!["omarchy".into(), "reminder".into(), "clear".into()], 4000).await?;
                                Ok("OK: reminders cleared".into())
                            })
                        }),
                    });
                }
                let Ok(mins) = arg1.parse::<u32>() else {
                    return Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Read,
                        capability: "omarchy:read",
                        target: None,
                        summary: "remind usage".into(),
                        run: Box::new(|| Box::pin(async { Ok("Usage: omarchy remind <minutes> <msg> | show | clear".into()) })),
                    });
                };
                let mins = mins.clamp(1, 1440);
                let msg = args.get(2..).map(|s| s.join(" ")).unwrap_or_default().trim().to_string();
                let clipped: String = if msg.is_empty() {
                    "Off-Grid LoRa reminder".into()
                } else {
                    msg.chars().take(120).collect()
                };
                Some(ActionPlan {
                    handler_name: "omarchy",
                    tier: CommandTier::Write,
                    capability: "omarchy:notify",
                    target: None,
                    summary: format!("set {}m reminder", mins),
                    run: Box::new(move || {
                        Box::pin(async move {
                            run_exec_no_shell(
                                vec!["omarchy".into(), "reminder".into(), mins.to_string(), clipped],
                                5000,
                            )
                            .await?;
                            Ok(format!("OK: reminder set for {}m", mins))
                        })
                    }),
                })
            }
            "theme" => Some(self.resolve_theme(args.get(1).map(String::as_str))),
            "mute" | "mic" | "nightlight" | "dnd" | "idle" | "power-profile" | "powerprofile" => {
                if !cfg.allow_controls {
                    return Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Read,
                        capability: "omarchy:read",
                        target: None,
                        summary: "controls disabled".into(),
                        run: Box::new(|| Box::pin(async { Ok("ERR: omarchy desktop controls disabled in settings".into()) })),
                    });
                }
                match sub.as_str() {
                    "mute" => Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Write,
                        capability: "omarchy:controls",
                        target: None,
                        summary: "toggle audio output mute".into(),
                        run: Box::new(|| {
                            Box::pin(async {
                                run_exec_no_shell(
                                    vec!["wpctl".into(), "set-mute".into(), "@DEFAULT_AUDIO_SINK@".into(), "toggle".into()],
                                    4000,
                                )
                                .await?;
                                Ok("OK: toggled audio mute".into())
                            })
                        }),
                    }),
                    "mic" => Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Write,
                        capability: "omarchy:controls",
                        target: None,
                        summary: "toggle microphone mute".into(),
                        run: Box::new(|| {
                            Box::pin(async {
                                run_exec_no_shell(vec!["omarchy".into(), "audio".into(), "input".into(), "mute".into()], 4000).await?;
                                Ok("OK: toggled mic mute".into())
                            })
                        }),
                    }),
                    "nightlight" => Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Write,
                        capability: "omarchy:controls",
                        target: None,
                        summary: "toggle Omarchy nightlight".into(),
                        run: Box::new(|| {
                            Box::pin(async {
                                run_exec_no_shell(vec!["omarchy".into(), "toggle".into(), "nightlight".into()], 4000).await?;
                                Ok("OK: toggled nightlight".into())
                            })
                        }),
                    }),
                    "dnd" => Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Write,
                        capability: "omarchy:controls",
                        target: None,
                        summary: "toggle Omarchy Do Not Disturb".into(),
                        run: Box::new(|| {
                            Box::pin(async {
                                run_exec_no_shell(
                                    vec!["omarchy".into(), "toggle".into(), "notification".into(), "silencing".into()],
                                    4000,
                                )
                                .await?;
                                Ok("OK: toggled notification DND".into())
                            })
                        }),
                    }),
                    "idle" => {
                        let mode = args.get(1).map(|s| s.to_ascii_lowercase()).unwrap_or_else(|| "toggle".into());
                        let valid_mode = match mode.as_str() {
                            "toggle" | "stay-awake" | "allow-idle" | "status" => mode,
                            _ => {
                                return Some(ActionPlan {
                                    handler_name: "omarchy",
                                    tier: CommandTier::Read,
                                    capability: "omarchy:read",
                                    target: None,
                                    summary: "idle usage".into(),
                                    run: Box::new(|| Box::pin(async { Ok("Usage: omarchy idle [toggle|stay-awake|allow-idle|status]".into()) })),
                                });
                            }
                        };
                        let is_read = valid_mode == "status";
                        Some(ActionPlan {
                            handler_name: "omarchy",
                            tier: if is_read { CommandTier::Read } else { CommandTier::Write },
                            capability: if is_read { "omarchy:read" } else { "omarchy:controls" },
                            target: None,
                            summary: format!("omarchy idle {}", valid_mode),
                            run: Box::new(move || {
                                Box::pin(async move {
                                    let out = run_exec_no_shell(
                                        vec!["omarchy".into(), "toggle".into(), "idle".into(), valid_mode.clone()],
                                        4000,
                                    )
                                    .await?;
                                    Ok(format!("OK(idle {}): {}", valid_mode, out))
                                })
                            }),
                        })
                    }
                    _ => {
                        let prof = args.get(1).map(|s| s.to_ascii_lowercase()).unwrap_or_default();
                        if prof.is_empty() {
                            return Some(ActionPlan {
                                handler_name: "omarchy",
                                tier: CommandTier::Read,
                                capability: "omarchy:read",
                                target: None,
                                summary: "list power profiles".into(),
                                run: Box::new(|| {
                                    Box::pin(async {
                                        let out = run_exec_no_shell(
                                            vec!["omarchy".into(), "powerprofiles".into(), "list".into(), "--active-state".into()],
                                            4000,
                                        )
                                        .await?;
                                        Ok(format!("Power: {}", out))
                                    })
                                }),
                            });
                        }
                        if !matches!(prof.as_str(), "power-saver" | "balanced" | "performance") {
                            return Some(ActionPlan {
                                handler_name: "omarchy",
                                tier: CommandTier::Read,
                                capability: "omarchy:read",
                                target: None,
                                summary: "power-profile usage".into(),
                                run: Box::new(|| Box::pin(async { Ok("Usage: omarchy power-profile [power-saver|balanced|performance]".into()) })),
                            });
                        }
                        Some(ActionPlan {
                            handler_name: "omarchy",
                            tier: CommandTier::Write,
                            capability: "omarchy:controls",
                            target: None,
                            summary: format!("set power profile {}", prof),
                            run: Box::new(move || {
                                Box::pin(async move {
                                    run_exec_no_shell(
                                        vec!["omarchy".into(), "powerprofiles".into(), "set".into(), "autodetect".into(), prof.clone()],
                                        5000,
                                    )
                                    .await?;
                                    Ok(format!("OK: power profile set to {}", prof))
                                })
                            }),
                        })
                    }
                }
            }
            "sleep" | "suspend" | "reboot" | "shutdown" => {
                if !cfg.allow_power {
                    return Some(ActionPlan {
                        handler_name: "omarchy",
                        tier: CommandTier::Read,
                        capability: "omarchy:read",
                        target: None,
                        summary: "power actions disabled".into(),
                        run: Box::new(|| Box::pin(async { Ok("ERR: omarchy sleep/reboot/shutdown disabled in settings".into()) })),
                    });
                }
                let action = sub.clone();
                let summary = format!("omarchy {}", action);
                Some(ActionPlan {
                    handler_name: "omarchy",
                    tier: CommandTier::Write,
                    capability: "omarchy:power",
                    target: None,
                    summary,
                    run: Box::new(move || {
                        Box::pin(async move {
                            match action.as_str() {
                                "sleep" | "suspend" => {
                                    run_exec_no_shell(vec!["systemctl".into(), "suspend".into()], 8000).await?;
                                    Ok(format!("OK: suspending {}", read_hostname()))
                                }
                                "reboot" => {
                                    run_exec_no_shell(vec!["omarchy".into(), "system".into(), "reboot".into()], 8000).await?;
                                    Ok(format!("OK: rebooting {}", read_hostname()))
                                }
                                _ => {
                                    run_exec_no_shell(vec!["omarchy".into(), "system".into(), "shutdown".into()], 8000).await?;
                                    Ok(format!("OK: shutting down {}", read_hostname()))
                                }
                            }
                        })
                    }),
                })
            }
            "tasks" => {
                let path = self.tasks_path();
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
            "open" | "launch" => {
                let query = args.get(1..).map(|s| s.join(" ")).unwrap_or_default();
                Some(self.resolve_open_app(&query))
            }
            "run" => {
                let name = args.get(1..).map(|s| s.join(" ")).unwrap_or_default();
                Some(self.resolve_run_task(&name))
            }
            _ => Some(ActionPlan {
                handler_name: "omarchy",
                tier: CommandTier::Read,
                capability: "omarchy:read",
                target: None,
                summary: "omarchy usage".into(),
                run: Box::new(|| {
                    Box::pin(async {
                        Ok("Omarchy: session|battery|lock|notify <msg>|remind <m> <msg>|theme [name]|mute|mic|nightlight|dnd|idle|power-profile|sleep|reboot|tasks|open <app>|run <name>".into())
                    })
                }),
            }),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::config::{save_tasks_file, TaskEntry, TasksFile};

    #[test]
    fn resolves_open_run_and_bare_allowlisted_tasks_only() {
        let dir = std::env::temp_dir().join(format!("omarchy-handler-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let tasks_path = dir.join("tasks.json");

        let mut tf = TasksFile::default();
        tf.tasks.insert(
            "omacalc".into(),
            TaskEntry {
                description: "Calculator".into(),
                kind: "desktop-app".into(),
                tier: "write".into(),
                exec: vec![],
                desktop_id: Some("omacalc".into()),
                timeout_ms: 8000,
            },
        );
        tf.tasks.insert(
            "omarchy-browser".into(),
            TaskEntry {
                description: "Browser".into(),
                kind: "desktop-app".into(),
                tier: "write".into(),
                exec: vec![],
                desktop_id: Some("omarchy-browser".into()),
                timeout_ms: 8000,
            },
        );
        tf.tasks.insert(
            "uptime".into(),
            TaskEntry {
                description: "Show host uptime".into(),
                kind: "exec".into(),
                tier: "read".into(),
                exec: vec!["uptime".into(), "-p".into()],
                desktop_id: None,
                timeout_ms: 5000,
            },
        );
        save_tasks_file(&tasks_path, &tf).unwrap();

        let cfg = OmarchyConfig {
            enabled: true,
            tasks_file: tasks_path.to_string_lossy().into_owned(),
            ..Default::default()
        };
        let handler = OmarchyHandler::with_shared(Arc::new(RwLock::new(cfg)), true);

        // open <key>, open <friendly description>, open <omarchy- suffix>
        let p1 = handler.resolve("open", &["omacalc".into()]).unwrap();
        assert_eq!(p1.capability, "tasks:run");
        assert_eq!(p1.target.as_deref(), Some("omacalc"));

        let p2 = handler.resolve("open", &["Calculator".into()]).unwrap();
        assert_eq!(p2.capability, "tasks:run");
        assert_eq!(p2.target.as_deref(), Some("omacalc"));

        let p3 = handler.resolve("open", &["browser".into()]).unwrap();
        assert_eq!(p3.capability, "tasks:run");
        assert_eq!(p3.target.as_deref(), Some("omarchy-browser"));

        // Bare task/app shorthand
        let p4 = handler.resolve("omacalc", &[]).unwrap();
        assert_eq!(p4.capability, "tasks:run");
        assert_eq!(p4.target.as_deref(), Some("omacalc"));

        let p5 = handler.resolve("uptime", &[]).unwrap();
        assert_eq!(p5.capability, "tasks:run");
        assert_eq!(p5.tier, CommandTier::Read);
        assert_eq!(p5.target.as_deref(), Some("uptime"));

        // Unique partial matching ("calc" -> "omacalc", "browser" -> "omarchy-browser")
        let p5b = handler.resolve("calc", &[]).unwrap();
        assert_eq!(p5b.capability, "tasks:run");
        assert_eq!(p5b.target.as_deref(), Some("omacalc"));

        // Top-level desktop shorthands without "omarchy" prefix
        let p_lock = handler.resolve("lock", &[]).unwrap();
        assert_eq!(p_lock.capability, "omarchy:lock");
        let p_mute = handler.resolve("mute", &[]).unwrap();
        assert_eq!(p_mute.capability, "omarchy:controls");
        let p_night = handler.resolve("night", &[]).unwrap();
        assert_eq!(p_night.capability, "omarchy:controls");
        let p_bat = handler.resolve("bat", &[]).unwrap();
        assert_eq!(p_bat.capability, "omarchy:read");
        // Destructive reboot stays behind explicit "omarchy reboot"
        assert!(handler.resolve("reboot", &[]).is_none());

        // Unlisted app via open returns safe read-tier error hint (NOT tasks:run!)
        let p6 = handler.resolve("open", &["evil-app".into()]).unwrap();
        assert_eq!(p6.capability, "tasks:list");
        assert_eq!(p6.target, None);

        // Unlisted bare verb returns None (falls through to unknown_cmd)
        assert!(handler.resolve("evil-app", &[]).is_none());

        let _ = fs::remove_dir_all(&dir);
    }
}
