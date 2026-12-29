# omarchy-mesh-bridge

**Standalone, zero-trust LoRa mesh bridge written in Rust** connecting an off-grid home radio running **[Off-Grid OS](https://offgrid.devsecai.sh/)** (MeshCore or Meshtastic) to **[My Own Data Center (MODC)](https://github.com/MyOwnDataCenter/Server)** and **Omarchy** desktop actions — with **zero modifications** to Off-Grid OS firmware and **zero fork** of MODC.

Licensed under **GNU GPL v3.0**. Compiles to a single stripped native binary with ~4 MB idle RAM, pure-Rust TLS (`rustls`), built-in Unicode terminal QR codes, and `zeroize` secret wiping in memory.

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
┌────────────────────────────────────────────────────────────────┐
│ omarchy-mesh-bridge (single Rust binary · systemd --user)      │
│  1. Radio Adapter    (radio/offgrid_http.rs — async reqwest)   │
│  2. Zero-Trust Gate  (auth.rs — DM-only · TOTP · Replay · Lock)│
│  3. Handler Router   (handlers/modc.rs + handlers/omarchy.rs)  │
│  4. LoRa Formatter   (UTF-8 <=154B replies + JSONL audit log)  │
└───────────────┬───────────────────────────────┬────────────────┘
                │ Loopback 127.0.0.1:2021       │ Allowlisted tokio::process
                ▼                               ▼
     [My Own Data Center (omarchyd)]     [Omarchy Desktop Actions]
   Apps · VMs · ZFS/Storage · Backups     Lock · Notify · Named Tasks
```

---

## Security Model (Built for Hostile RF)

LoRa is a public radio medium. This bridge enforces strict defense-in-depth before executing anything:

1. **Timed Single-Use LoRa Pairing (`omarchy-mesh-bridge pair`):** Pairing is OFF by default. Opening a 120s window generates a single-use 40-bit unambiguous code (`PAIR XXXX-XXXX`, auto-aborts after 3 bad guesses), displays incoming node ID, protocol, PKI flag, and RSSI/SNR/hop count on your local Omarchy screen for physical proximity verification, and requires explicit `[y/N]` approval.
2. **Per-Device TOTP Isolation & Instant Revocation:** Every paired radio receives its own unique RFC 6238 TOTP secret (and optional `owner` vs `readonly` role). The TOTP secret **never travels over LoRa** — it is rendered locally in your terminal as a built-in pure-Rust Unicode QR code and `otpauth://` URI. Losing a radio only requires `omarchy-mesh-bridge revoke <!nodeId>` (hot-reloaded live by the running daemon via config `mtime`).
3. **Memory-Hardened Secrets & Constant-Time Checks:** TOTP secrets, PINs, radio API PINs, and MODC tokens are zeroized on drop (`zeroize`) and compared in constant time (`subtle`). Config files are atomically saved `chmod 0600` inside `0700` directories.
4. **Direct Messages Only + Replay Defense:** Public/group channel traffic and unlisted peers are silently ignored. Consumed 30-second TOTP steps are persisted in `state.json` so replayed RF captures are rejected.
5. **2-Step Challenge Fallback (Optional, No Clock Needed):** Mutating commands sent without a TOTP code (when a PIN is configured) trigger a 1-time 4-digit random nonce valid for 90 seconds (`Reply: OK 4829 <pin>`).
6. **No Arbitrary Shell (`sh -c`):** MODC commands call typed `/trpc/` procedures on `127.0.0.1:2021` (with automatic `401` → `user.refreshNativeAccess`). Direct Omarchy tasks execute only pre-registered argv arrays from `tasks.json` via `tokio::process::Command` with zero shell interpolation.
7. **Brute-Force Lockout & Audit Log:** 5 failed auth attempts trigger a 15-minute lockout (`lockoutSec: 900`). Every decision is recorded to `~/.local/state/omarchy-mesh-bridge/audit.jsonl`.

---

## Build & Install

Requires a Rust toolchain (`rustc` / `cargo`):

```bash
cargo build --release
install -Dm755 target/release/omarchy-mesh-bridge ~/.local/bin/omarchy-mesh-bridge
```

Make sure `~/.local/bin` is on your `PATH`.

---

## Quick Start

### 1. Run the Setup Wizard
```bash
omarchy-mesh-bridge init
```
Creates `~/.config/omarchy-mesh-bridge/config.json` (`chmod 0600`) with your home Off-Grid OS radio URL and local MODC `omarchyd` address, plus starter `~/.config/omarchy-mesh-bridge/tasks.json`.

### 2. Pair Your Field Radio Over LoRa DM
```bash
# Full control (owner) pairing window (default 120s):
omarchy-mesh-bridge pair --label "My T-Deck Plus"

# Or read-only pairing (can query status/storage/backups, blocked from restarts/locks):
omarchy-mesh-bridge pair --label "Family Radio" --role readonly
```
1. Send `PAIR XXXX-XXXX` as a **Direct Message** from your T-Deck or phone to your home gateway.
2. Verify the displayed Node ID, sender name, PKI flag, and close-range RSSI/SNR/hops on your Omarchy terminal and type `y`.
3. Scan the local terminal QR code / `otpauth://` URI into your authenticator app (the TOTP secret is **never** sent over RF).

Manage paired radios anytime (the running daemon hot-reloads automatically):
```bash
omarchy-mesh-bridge devices            # list paired devices & roles
omarchy-mesh-bridge revoke !20edcf8f   # immediately revoke a lost/stolen device
omarchy-mesh-bridge totp !20edcf8f     # print live 6-digit TOTP for testing
```

### 3. Verify Connectivity & Start
```bash
omarchy-mesh-bridge test
omarchy-mesh-bridge run

# Or install as a hardened systemd --user service:
mkdir -p ~/.config/systemd/user
cp systemd/omarchy-mesh-bridge.service ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now omarchy-mesh-bridge.service
journalctl --user -u omarchy-mesh-bridge -f
```

---

## Command Reference (Sent Over Encrypted LoRa DM)

Prefix commands with your current 6-digit TOTP code (`482910 <command>`):

### MODC (`src/handlers/modc.rs` → `127.0.0.1:2021/trpc/`)
| Command | Tier | Description |
|---|---|---|
| `status` | Read | Host CPU, RAM, disk, temp, uptime, and MODC version |
| `apps` | Read | List installed MODC Podman apps and status |
| `app start\|stop\|restart <appId>` | Write | Control a MODC app lifecycle |
| `vms` | Read | List MODC libvirt VMs and states |
| `vm start\|stop\|restart <id>` | Write | Control a MODC virtual machine |
| `storage` | Read | Storage pools and health summary |
| `backups` | Read | Latest MODC backup status |
| `backup run` | Write | Trigger an immediate MODC backup (`backups.runNow`) |
| `swarm` | Read | List joined Omarchy/MODC computers |
| `theme <slug>` | Write | Switch Omarchy theme via `omarchy.setTheme` |
| `approve <actionId>` / `reject <actionId>` | Write | Approve or reject a pending MODC Assistant action |

### Omarchy Direct (`src/handlers/omarchy.rs`)
| Command | Tier | Description |
|---|---|---|
| `omarchy session` | Read | Hostname, uptime, load average, and desktop session state |
| `omarchy lock` | Write | Lock local Omarchy session (`loginctl lock-session`) |
| `omarchy notify <message>` | Write | Pop an urgent desktop notification (`notify-send`) |
| `omarchy tasks` | Read | List registered safe task names from `tasks.json` |
| `omarchy run <taskName>` | Read/Write | Run an explicitly allowlisted argv task from `tasks.json` |

### General
- `help` — returns compact command summary (`<=154B`)
- `OK <nonce> [pin]` / `NO <nonce>` — confirms or cancels a pending 2-step write challenge

---

## Development & Tests

```bash
cargo test
cargo clippy --all-targets -- -D warnings
```

The test suite verifies RFC 6238 TOTP vectors, Base32 encoding, pairing session expiry & 3-bad-code abort, strict monotonic TOTP replay blocking, public-channel silent drop, unlisted-sender drop, `readonly` role enforcement, 5-attempt lockout, 2-step PIN challenge confirmation, UTF-8 byte-safe `<=154B` LoRa chunk splitting, and a full async end-to-end integration test (`tests/integration.rs`) against live mock Off-Grid OS and mock `omarchyd` HTTP servers including automatic `401` token refresh and live config hot-reload on pair/revoke.

---

## Extending the Bridge

- **New Command Integrations:** Implement the `Handler` trait (`src/handlers/mod.rs`) and register it in `src/main.rs` (e.g., Home Assistant, weather InfoBots, Telnyx alerts).
- **New Radio Transports:** Implement the `RadioAdapter` trait (`src/radio/mod.rs`) to add direct USB serial, MeshCore TCP `:5000`, or Meshtastic protobuf TCP `:4403` without touching auth or command handlers.
