# omarchy-mesh-bridge

**Standalone, zero-trust LoRa mesh bridge** connecting an off-grid home radio running **[Off-Grid OS](https://offgrid.devsecai.sh/)** (MeshCore or Meshtastic) to **[My Own Data Center (MODC)](https://github.com/MyOwnDataCenter/Server)** and **Omarchy** desktop actions — with **zero modifications** to Off-Grid OS firmware and **zero fork** of MODC.

Manage everything from **CLI**, the **native Omarchy top-bar widget** (`plugin/marcho.mesh-bridge/`), or the **native Qt Quick Manager GUI** (`gui/`), backed by reusable **capability profiles** and a 1-click **Host Mode** ceiling / pause switch.

Licensed under **GNU GPL v3.0**. Core engine compiles to a single stripped Rust binary (~3 MB, ~4 MB idle RAM) with pure-Rust TLS (`rustls`), built-in Unicode terminal QR codes, and `zeroize` secret wiping in memory.

---

## Architecture

```text
[Field Device: T-Deck Plus / Phone]
        │  Encrypted LoRa DM (MeshCore or Meshtastic) + 6-digit TOTP
        ▼
[Local LoRa Repeaters]
        ▼
[Home Radio running Off-Grid OS (Heltec V3 / T-Deck)]
        │  LAN REST: GET /api/v1/mesh/state  &  POST /api/v1/mesh/send
        ▼
┌────────────────────────────────────────────────────────────────────┐
│ omarchy-mesh-bridge (single Rust binary · systemd --user + CLI)    │
│  1. Radio Adapter     (radio/offgrid_http.rs — async reqwest)      │
│  2. Profile RBAC Gate (Device Profile ∩ Host Mode · TOTP · Replay) │
│  3. Handler Router    (handlers/modc.rs + handlers/omarchy.rs)     │
│  4. Safe Launcher     (fixed argv tasks + Hyprland desktop apps)   │
└──────────────┬──────────────────┬──────────────────┬───────────────┘
               │ 127.0.0.1:2021   │ No-shell exec    │ JSON CLI control
               ▼                  ▼                  ▼
      [MODC (omarchyd)]     [Omarchy Desktop]   [Top-Bar QML Plugin]
   Apps · VMs · Backups    Lock · Notify · Apps   + [Qt Quick Manager]
```

---

## Security & Profile RBAC Model

LoRa is a public radio medium. This bridge enforces strict defense-in-depth before executing anything:

1. **Profile-Based Capabilities (`Device Profile ∩ Active Host Mode`):**
   - Create reusable profiles (`home-admin`, `travel-gobag`, `observer`, or custom profiles like `media-remote`) specifying exact **skills** (`modc:read`, `modc:apps`, `modc:vms`, `modc:backups`, `modc:theme`, `modc:assistant`, `omarchy:read`, `omarchy:lock`, `omarchy:notify`, `tasks:list`, `tasks:run`), **scoped MODC app/VM IDs**, and **allowlisted commands / installed desktop apps**.
   - Assign a profile per paired radio, and optionally flip the **Active Host Mode** in 1 click from the top status bar or CLI (`normal`, `profile:<ceiling>`, or `paused`). Effective permission is always the intersection of both — LoRa traffic can never escalate its own profile.
2. **Timed Single-Use LoRa Pairing (`pair`):** Pairing is OFF by default. Opening a 120s window generates a single-use 40-bit code (`PAIR XXXX-XXXX`, auto-aborts after 3 bad guesses), shows Node ID / protocol / PKI / RSSI / SNR / hops locally for proximity verification, and requires explicit host approval.
3. **Per-Device TOTP Isolation & Instant Revocation:** Every paired radio receives its own RFC 6238 TOTP secret rendered locally (terminal Unicode QR or GUI dialog) — **never** transmitted over LoRa. Revoking a lost radio hot-reloads live in the running daemon.
4. **Memory-Hardened Secrets & Constant-Time Checks:** Secrets and tokens use `zeroize` (`ZeroizeOnDrop` / `Zeroizing`) and `subtle::ConstantTimeEq`. Config files are saved atomically `chmod 0600` inside `0700` directories.
5. **No Arbitrary Shell (`sh -c`):** MODC commands call typed `/trpc/` endpoints on `127.0.0.1:2021`. Custom tasks run fixed argv arrays (`tokio::process::Command`), and allowlisted installed desktop apps launch via validated XDG desktop IDs (`hyprctl dispatch exec gtk-launch <id>`).
6. **Replay Defense, Lockout & Audit Log:** Monotonic 30-second TOTP step tracking blocks RF replays; 5 failed auth attempts trigger a 15-minute lockout; every decision is logged to `~/.local/state/omarchy-mesh-bridge/audit.jsonl`.

---

## Build & Install

### 1. Rust Bridge Daemon & CLI (Required)
```bash
cargo build --release
install -Dm755 target/release/omarchy-mesh-bridge ~/.local/bin/omarchy-mesh-bridge
```

### 2. Native Omarchy Qt Quick Manager GUI (`gui/`)
```bash
cd gui
./bin/build
cmake --install build --prefix ~/.local
```
Adds **Mesh Bridge** (`mesh-bridge`) to your Omarchy app launcher (`Super + Space`), following your Omarchy theme, Hyprland rounding, and language live.

### 3. Native Omarchy Top-Bar Plugin (`plugin/marcho.mesh-bridge/`)
```bash
mkdir -p ~/.config/omarchy/plugins
cp -r plugin/marcho.mesh-bridge ~/.config/omarchy/plugins/marcho.mesh-bridge
omarchy-shell shell reloadPlugins
omarchy bar put marcho.mesh-bridge --section right
```
- **Left click** top-bar radio icon: opens the status popup (daemon status, 1-click Host Mode / Pause switcher, recent LoRa activity, **Open Manager**, **Pair Radio**, **Start/Restart Daemon**).
- **Right click:** instant Pause / Resume toggle.
- **Middle click:** open the full Manager GUI directly.

---

## Manager GUI Keyboard Shortcuts

| Key | Action |
|---|---|
| `1` – `5` | Switch section (Overview, Profiles, Commands & Apps, Devices, Activity & Settings) |
| `Space` | Pause or resume bridge |
| `P` | Open radio pairing window |
| `R` | Refresh status and audit log |
| `?` | Show or hide keyboard shortcuts |
| `Q` | Quit |

---

## CLI Quick Start

```bash
# 1. Guided setup (creates chmod 0600 ~/.config/omarchy-mesh-bridge/config.json)
omarchy-mesh-bridge init

# 2. Pair a field radio and assign a profile
omarchy-mesh-bridge pair --label "My T-Deck Plus" --profile home-admin
omarchy-mesh-bridge pair --label "Go-Bag Heltec" --profile travel-gobag

# 3. Manage profiles, host mode, devices, and allowlisted tasks/apps
omarchy-mesh-bridge status
omarchy-mesh-bridge mode paused               # instant lockdown
omarchy-mesh-bridge mode profile:observer     # cap all radios to observer
omarchy-mesh-bridge mode normal               # restore per-device profiles
omarchy-mesh-bridge profiles list
omarchy-mesh-bridge devices
omarchy-mesh-bridge device-profile !20edcf8f travel-gobag
omarchy-mesh-bridge revoke !20edcf8f
omarchy-mesh-bridge desktop-apps              # discover installed .desktop apps
omarchy-mesh-bridge tasks add-app --name obs --desktop-id com.obsproject.Studio
omarchy-mesh-bridge tasks add-command --name uptime --tier read -- uptime -p

# 4. Run foreground or install systemd --user service
omarchy-mesh-bridge test
omarchy-mesh-bridge run

mkdir -p ~/.config/systemd/user
cp systemd/omarchy-mesh-bridge.service ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now omarchy-mesh-bridge.service
```

Every management subcommand also accepts `--json` (and `pair --json-stream`) for scripting and UI integration.

---

## LoRa DM Command Reference

Prefix commands with your current 6-digit TOTP code (`482910 <command>`):

### MODC (`127.0.0.1:2021/trpc/`)
| Command | Capability | Description |
|---|---|---|
| `status` | `modc:read` | Host CPU, RAM, temp, uptime, and MODC version |
| `apps` | `modc:read` | List installed MODC Podman apps |
| `app start\|stop\|restart <appId>` | `modc:apps` | Control a MODC app (scoped by `allowedModcApps`) |
| `vms` | `modc:read` | List MODC libvirt VMs |
| `vm start\|stop\|restart <id>` | `modc:vms` | Control a MODC VM (scoped by `allowedModcVms`) |
| `storage` | `modc:read` | Storage pools and health summary |
| `backups` / `backup run` | `modc:read` / `modc:backups` | View backup status or trigger `backups.runNow` |
| `swarm` | `modc:read` | List joined Omarchy/MODC computers |
| `theme [slug]` | `modc:read` / `modc:theme` | List or switch Omarchy theme |
| `approve <id>` / `reject <id>` | `modc:assistant` | Approve or reject a pending MODC Assistant action |

### Omarchy Desktop & Tasks (Works Standalone — No MODC Required)
| Command | Capability | Description |
|---|---|---|
| `status` / `omarchy session` | `omarchy:read` | Hostname, uptime, load, battery, and active Omarchy theme (`status` answers Omarchy natively when MODC is off) |
| `omarchy battery` | `omarchy:read` | Laptop battery percentage and draw/charge status |
| `omarchy lock` | `omarchy:lock` | Lock local Omarchy session (`loginctl lock-session`) |
| `omarchy notify <message>` | `omarchy:notify` | Send desktop notification (`notify-send`) |
| `omarchy remind <mins> <msg>` | `omarchy:notify` | Set a native Omarchy reminder (`show` / `clear` also supported) |
| `omarchy theme [name]` | `omarchy:read` / `omarchy:theme` | List themes or switch live via `omarchy theme set <name>` |
| `omarchy mute` / `omarchy mic` | `omarchy:controls` | Toggle speaker or microphone mute |
| `omarchy nightlight` / `omarchy dnd` | `omarchy:controls` | Toggle Omarchy nightlight or Do Not Disturb |
| `omarchy idle [stay-awake\|allow-idle]` | `omarchy:controls` | Control Omarchy idle/sleep behavior |
| `omarchy power-profile [name]` | `omarchy:controls` | View or set `power-saver` / `balanced` / `performance` |
| `omarchy sleep` / `reboot` / `shutdown` | `omarchy:power` | High-privilege power actions (disabled by default in Settings) |
| `tasks` / `omarchy tasks` | `tasks:list` | List allowlisted custom commands & installed desktop apps |
| `run <name>` / `omarchy run <name>` | `tasks:run` | Run allowlisted command or launch desktop app on Hyprland (scoped by `allowedTasks`) |

---

## Development & Tests

```bash
# Rust engine unit + end-to-end integration tests & lints
cargo test
cargo clippy --all-targets -- -D warnings

# Native Qt Quick Manager GUI offscreen tests & QML lint
cd gui && ./bin/test
/usr/lib/qt6/bin/qmllint --unqualified disable gui/src/Main.qml

# Omarchy top-bar plugin validation & offscreen render
omarchy plugin validate plugin/marcho.mesh-bridge
omarchy agent look plugin plugin/marcho.mesh-bridge --set popupOpen=true
```
