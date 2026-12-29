# omarchy-mesh-bridge

**Standalone, zero-trust LoRa mesh bridge** connecting an off-grid home radio running **[Off-Grid OS](https://offgrid.devsecai.sh/)** (MeshCore or Meshtastic) to **[My Own Data Center (MODC)](https://github.com/MyOwnDataCenter/Server)** and **Omarchy** desktop actions — with **zero modifications** to Off-Grid OS firmware and **zero fork** of MODC.

Licensed under **GNU GPL v3.0**. Zero external npm dependencies (Node.js ≥ 20 ESM).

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
│ omarchy-mesh-bridge (systemd --user on your Omarchy/MODC host) │
│  1. Radio Adapter    (polls Off-Grid OS LAN API)               │
│  2. Zero-Trust Gate  (DM-only · Peer Allowlist · TOTP · Replay)│
│  3. Handler Router   (handlers/modc.mjs + handlers/omarchy.mjs)│
│  4. LoRa Formatter   (word-aware <=154B replies + JSONL audit) │
└───────────────┬───────────────────────────────┬────────────────┘
                │ Loopback 127.0.0.1:2021       │ Allowlisted execFile()
                ▼                               ▼
     [My Own Data Center (omarchyd)]     [Omarchy Desktop Actions]
   Apps · VMs · ZFS/Storage · Backups     Lock · Notify · Named Tasks
```

---

## Security Model (Built for Hostile RF)

LoRa is a public radio medium. This bridge enforces strict defense-in-depth before executing anything:

1. **Timed Single-Use LoRa Pairing (`omarchy-mesh-bridge pair`):** Pairing is OFF by default. Opening a 120s window generates a single-use 40-bit code (`PAIR XXXX-XXXX`, auto-aborts after 3 bad guesses), displays incoming node ID + RSSI/SNR/hop count on your local Omarchy screen for physical verification, and requires explicit `[y/N]` approval.
2. **Per-Device TOTP Isolation & Instant Revocation:** Every paired radio receives its own unique RFC 6238 TOTP secret (and optional `owner` vs `readonly` role). The TOTP secret **never travels over LoRa** — it is only shown locally on your Omarchy terminal (with QR code if `qrencode` is installed). Losing a radio only requires `omarchy-mesh-bridge revoke <!nodeId>` (hot-reloaded live by the running daemon).
3. **Direct Messages Only + Replay Defense:** Public/group channel traffic and unlisted peers are silently ignored. Consumed 30-second TOTP steps are persisted in `state.json` so replayed RF captures are rejected.
4. **2-Step Challenge Fallback (Optional, No Clock Needed):** Mutating commands sent without a TOTP code (when a PIN is configured) trigger a 1-time 4-digit random nonce valid for 90 seconds (`Reply: OK 4829 <pin>`).
5. **No Arbitrary Shell (`sh -c`):** MODC commands call typed `/trpc/` procedures on `127.0.0.1:2021`. Direct Omarchy tasks execute only pre-registered `execFile()` argv arrays from `tasks.json`.
6. **Brute-Force Lockout & Audit Log:** 5 failed auth attempts trigger a 15-minute lockout (`lockoutSec: 900`). Every decision is recorded to `~/.local/state/omarchy-mesh-bridge/audit.jsonl`.

---

## Quick Start

### 1. Run the Setup Wizard
```bash
npm run init
```
Creates `~/.config/omarchy-mesh-bridge/config.json` (`chmod 0600`) with your home Off-Grid OS radio URL and local MODC `omarchyd` address.

### 2. Pair Your Field Radio Over LoRa DM
```bash
# Full control (owner) pairing window (default 120s):
omarchy-mesh-bridge pair --label "My T-Deck Plus"

# Or read-only pairing (can query status/storage/backups, blocked from restarts/locks):
omarchy-mesh-bridge pair --label "Family Radio" --role readonly
```
1. Send `PAIR XXXX-XXXX` as a **Direct Message** from your T-Deck or phone to your home gateway.
2. Verify the displayed Node ID, sender name, PKI flag, and close-range RSSI/hops on your Omarchy terminal and type `y`.
3. Scan the local QR code / `otpauth://` URI into your authenticator app (the TOTP secret is **never** sent over RF).

Manage paired radios anytime (the running daemon hot-reloads automatically):
```bash
omarchy-mesh-bridge devices            # list paired devices & roles
omarchy-mesh-bridge revoke !20edcf8f   # immediately revoke a lost/stolen device
omarchy-mesh-bridge totp !20edcf8f     # print live 6-digit TOTP for testing
```

### 3. Verify Connectivity & Start
```bash
npm run check
npm start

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

### MODC (`handlers/modc.mjs` → `127.0.0.1:2021/trpc/`)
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

### Omarchy Direct (`handlers/omarchy.mjs`)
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

Zero external dependencies — runs on built-in Node.js `node:test`:

```bash
npm test
```

The test suite verifies TOTP generation/verification, strict replay blocking, public-channel silent drop, unlisted-sender drop, 5-attempt lockout, 2-step challenge confirmation, `<=154B` LoRa chunk splitting, and a full end-to-end integration test against live mock Off-Grid OS and mock `omarchyd` HTTP servers.

---

## Adding More Bridges (Drop-In Handlers)

Every handler in `src/handlers/` is a plain ES module exporting `{ name, commands, handle(cmd, ctx) }`. Adding a new integration (Home Assistant, weather InfoBots, Telnyx alerts) requires only adding a handler file — no plugin runtime required.
