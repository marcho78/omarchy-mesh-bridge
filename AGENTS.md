# Agent Instructions — Omarchy Mesh Bridge (`omarchy-mesh-bridge`)

> Zero-trust standalone Rust daemon, native Qt Quick Manager GUI (`gui/`), and Omarchy top-bar Quickshell plugin (`plugin/marcho.mesh-bridge/`) bridging an Off-Grid OS home radio to **Omarchy** desktop controls and optional **My Own Data Center (MODC)**.

## Branching & CI Workflow

- **`main` is protected.** Never commit or push directly to `main`.
- **Default working branch:** `develop`. Branch short-lived `feat/<name>` or `fix/<name>` branches from `develop`, test locally, merge to `develop`, then open a PR `develop` → `main`.
- **Required CI gate on `main`:** `.github/workflows/ci.yml` (`Rust Clippy, Tests & Release Build`).

## Mandatory Local Verification Before Pushing

```bash
# Rust core daemon & CLI (must have 0 warnings and all tests green)
cargo clippy --all-targets -- -D warnings
cargo test
cargo build --release

# If gui/ changed:
cmake --build gui/build
gui/bin/test

# If plugin/marcho.mesh-bridge/ changed:
omarchy plugin validate plugin/marcho.mesh-bridge
```

## Hard Engineering Guardrails

- **Strict project separation:** Keep this repo 100% separate from `offgrid-os` (`/home/marcho/projects/lilyos`) and `MyOwnDataCenter/Server`. Communicate with the home radio exclusively over its HTTP companion API.
- **Omarchy first-class, MODC optional:** Native Omarchy desktop controls (`status`, `theme`, `omarchy ...`, installed `.desktop` app launching) must work cleanly when `modc.enabled == false`. Hide MODC-only UI sections when MODC is disabled.
- **Zero-trust security model:** Enforced permissions are always `Device Profile ∩ Active Host Mode` (`normal`, `profile:<id>`, `paused`). Never bypass peer allowlist, TOTP replay protection, two-step confirmation for destructive commands, or `0600` file permissions on config/state/audit files.
- **Config normalization:** Preserve `Config::default()` and `Config::normalize()` populating `stateFile` and `auditLogFile` defaults.
- **Never commit runtime files:** `config.json`, `tasks.json`, `state.json`, `audit.jsonl`, and `*.local.json` are gitignored and contain live secrets/state.

## Local Lab Notes

If a local, gitignored `GEMINI.md` exists in the repository root, read it for machine-specific test hosts and deployment notes. Never stage or commit `GEMINI.md`.
