use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct DesktopApp {
    pub desktop_id: String,
    pub name: String,
    pub comment: String,
    pub icon: String,
    pub exec: String,
    pub terminal: bool,
    pub source_path: String,
}

/// Strict validation for XDG desktop IDs (e.g. "obsidian", "com.obsproject.Studio").
pub fn is_safe_desktop_id(id: &str) -> bool {
    !id.is_empty()
        && id.len() <= 128
        && !id.contains("..")
        && !id.starts_with('.')
        && !id.starts_with('-')
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
}

fn parse_desktop_file(path: &Path) -> Option<DesktopApp> {
    let stem = path.file_stem()?.to_str()?.trim();
    if !is_safe_desktop_id(stem) {
        return None;
    }
    let raw = fs::read_to_string(path).ok()?;
    let mut in_entry = false;
    let mut entry_type = String::new();
    let mut name = String::new();
    let mut comment = String::new();
    let mut icon = String::new();
    let mut exec = String::new();
    let mut no_display = false;
    let mut hidden = false;
    let mut terminal = false;

    for line in raw.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if trimmed.starts_with('[') && trimmed.ends_with(']') {
            in_entry = trimmed == "[Desktop Entry]";
            continue;
        }
        if !in_entry {
            continue;
        }
        let Some((k, v)) = trimmed.split_once('=') else {
            continue;
        };
        let key = k.trim();
        let val = v.trim();
        match key {
            "Type" => entry_type = val.to_string(),
            "Name" => name = val.to_string(),
            "Comment" | "GenericName" if comment.is_empty() => comment = val.to_string(),
            "Icon" => icon = val.to_string(),
            "Exec" => exec = val.to_string(),
            "NoDisplay" => no_display = val.eq_ignore_ascii_case("true"),
            "Hidden" => hidden = val.eq_ignore_ascii_case("true"),
            "Terminal" => terminal = val.eq_ignore_ascii_case("true"),
            _ => {}
        }
    }

    if entry_type != "Application" || no_display || hidden || name.is_empty() || exec.is_empty() {
        return None;
    }

    Some(DesktopApp {
        desktop_id: stem.to_string(),
        name,
        comment,
        icon,
        exec,
        terminal,
        source_path: path.to_string_lossy().into_owned(),
    })
}

fn scan_dir(dir: &Path, out: &mut BTreeMap<String, DesktopApp>) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        if path.extension().and_then(|e| e.to_str()) != Some("desktop") {
            continue;
        }
        if let Some(app) = parse_desktop_file(&path) {
            out.insert(app.desktop_id.clone(), app);
        }
    }
}

/// Discover installed desktop applications (user overrides system entries by desktop_id).
pub fn discover_desktop_apps() -> Vec<DesktopApp> {
    let mut map: BTreeMap<String, DesktopApp> = BTreeMap::new();
    let home = crate::config::home_dir();
    let dirs: Vec<PathBuf> = vec![
        PathBuf::from("/usr/share/applications"),
        PathBuf::from("/usr/local/share/applications"),
        home.join(".local/share/flatpak/exports/share/applications"),
        PathBuf::from("/var/lib/flatpak/exports/share/applications"),
        home.join(".local/share/applications"),
    ];
    for dir in dirs {
        scan_dir(&dir, &mut map);
    }
    let mut list: Vec<DesktopApp> = map.into_values().collect();
    list.sort_by_key(|a| a.name.to_ascii_lowercase());
    list
}

/// Discover an active Hyprland instance signature when running under systemd --user without env.
pub fn discover_hyprland_signature() -> Option<String> {
    if let Ok(sig) = std::env::var("HYPRLAND_INSTANCE_SIGNATURE") {
        if !sig.trim().is_empty() {
            return Some(sig);
        }
    }
    let runtime_dir = std::env::var("XDG_RUNTIME_DIR").ok()?;
    let hypr_dir = Path::new(&runtime_dir).join("hypr");
    let entries = fs::read_dir(hypr_dir).ok()?;
    let mut best: Option<(std::time::SystemTime, String)> = None;
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_dir() {
            continue;
        }
        if !path.join(".socket.sock").exists() {
            continue;
        }
        let name = entry.file_name().to_string_lossy().into_owned();
        let mtime = entry
            .metadata()
            .and_then(|m| m.modified())
            .unwrap_or(std::time::UNIX_EPOCH);
        if best.as_ref().is_none_or(|(prev, _)| mtime > *prev) {
            best = Some((mtime, name));
        }
    }
    best.map(|(_, sig)| sig)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_desktop_ids_and_parses_desktop_file() {
        assert!(is_safe_desktop_id("com.obsproject.Studio"));
        assert!(is_safe_desktop_id("obsidian"));
        assert!(!is_safe_desktop_id("../evil"));
        assert!(!is_safe_desktop_id("foo;rm -rf /"));
        assert!(!is_safe_desktop_id(""));

        let dir = std::env::temp_dir().join(format!("omarchy-apps-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let f = dir.join("sample-app.desktop");
        fs::write(
            &f,
            "[Desktop Entry]\nType=Application\nName=Sample App\nComment=Demo tool\nIcon=utilities-terminal\nExec=/usr/bin/sample %U\nTerminal=false\n",
        )
        .unwrap();
        let parsed = parse_desktop_file(&f).unwrap();
        assert_eq!(parsed.desktop_id, "sample-app");
        assert_eq!(parsed.name, "Sample App");
        assert_eq!(parsed.comment, "Demo tool");
        let _ = fs::remove_dir_all(&dir);
    }
}
