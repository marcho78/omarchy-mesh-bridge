#!/usr/bin/env node
import { execFileSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { stdin, stdout } from 'node:process';
import { createInterface } from 'node:readline/promises';
import { fileURLToPath } from 'node:url';
import {
  DEFAULT_CONFIG_PATH,
  DEFAULT_TASKS_PATH,
  formatNodeIdHex,
  loadConfig,
  parseNodeId,
  saveSecureJson,
} from '../src/config.mjs';
import { BridgeDaemon } from '../src/daemon.mjs';
import { createModcHandler } from '../src/handlers/modc.mjs';
import { createOmarchyHandler } from '../src/handlers/omarchy.mjs';
import { ModcClient } from '../src/modc-client.mjs';
import { PairingSession, commitPairedPeer, revokePairedPeer } from '../src/pairing.mjs';
import { OffGridHttpAdapter } from '../src/radio/offgrid-http.mjs';
import { buildTotpUri, generateTotpSecret, totpCode } from '../src/totp.mjs';

const REPO_ROOT = fileURLToPath(new URL('../', import.meta.url));
const [, , cmd = 'help', ...restArgs] = process.argv;

function parseFlag(args, name, fallback = '') {
  const idx = args.indexOf(name);
  if (idx >= 0 && idx + 1 < args.length) return args[idx + 1];
  return fallback;
}

function tryPrintQr(uri) {
  try {
    const out = execFileSync('qrencode', ['-t', 'ANSIUTF8', '-m', '2', uri], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] });
    console.log(out);
  } catch {
    // qrencode optional; otpauth URI + Base32 secret are always printed below
  }
}

async function cmdInit() {
  const rl = createInterface({ input: stdin, output: stdout });
  try {
    console.log('\nOmarchy Mesh Bridge — Guided Setup\n');
    const radioUrl = (await rl.question('Home Off-Grid OS radio URL [http://192.168.1.154]: ')).trim() || 'http://192.168.1.154';
    const modcUrl = (await rl.question('Local MODC omarchyd URL [http://127.0.0.1:2021]: ')).trim() || 'http://127.0.0.1:2021';
    const deviceToken = (await rl.question('MODC deviceToken (leave blank to add later): ')).trim();
    const pin = (await rl.question('Optional challenge fallback PIN (leave blank for TOTP-only): ')).trim();
    const peerRaw = (await rl.question('Optional initial node ID to allow now (leave blank to use `pair` command): ')).trim();

    const allowedPeers = [];
    let initialTotp = '';
    let initialUri = '';
    if (peerRaw) {
      const peerId = parseNodeId(peerRaw);
      if (!peerId) throw new Error(`Invalid node ID '${peerRaw}'. Use hex like !20edcf8f or uint32.`);
      const peerLabel = (await rl.question('Field device label [My T-Deck Plus]: ')).trim() || 'My T-Deck Plus';
      initialTotp = generateTotpSecret();
      allowedPeers.push({
        nodeId: peerId,
        nodeIdHex: formatNodeIdHex(peerId),
        label: peerLabel,
        role: 'owner',
        totpSecret: initialTotp,
        requirePki: false,
        pairedAt: new Date().toISOString(),
      });
      initialUri = buildTotpUri({ secret: initialTotp, account: `${peerLabel} (${formatNodeIdHex(peerId)})` });
    }

    const cfg = {
      radio: { adapter: 'offgrid-http', baseUrl: radioUrl, apiPin: '', pollIntervalMs: 1500, maxReplyBytes: 154, maxReplyChunks: 2 },
      security: {
        requireDm: true,
        requirePkiWhenAvailable: false,
        allowedPeers,
        totpSecret: '',
        pin,
        requireTotpForReads: true,
        challengeTtlSec: 90,
        maxFailedAttempts: 5,
        lockoutSec: 900,
      },
      modc: { enabled: true, baseUrl: modcUrl, deviceToken, accessToken: '' },
      omarchy: { enabled: true, tasksFile: DEFAULT_TASKS_PATH, allowLock: true, allowNotify: true },
    };

    const saved = saveSecureJson(DEFAULT_CONFIG_PATH, cfg);
    if (!existsSync(DEFAULT_TASKS_PATH)) {
      mkdirSync(dirname(DEFAULT_TASKS_PATH), { recursive: true, mode: 0o700 });
      copyFileSync(join(REPO_ROOT, 'tasks.example.json'), DEFAULT_TASKS_PATH);
    }

    console.log(`\nSaved config (chmod 0600): ${saved}`);
    if (initialTotp) {
      console.log(`\nTOTP Secret:\n  ${initialTotp}\nOTPAuth URI:\n  ${initialUri}\n`);
      tryPrintQr(initialUri);
    } else {
      console.log('\nNext step — pair your field radio over an encrypted LoRa DM:');
      console.log('  omarchy-mesh-bridge pair --label "My T-Deck Plus"\n');
    }
  } finally {
    rl.close();
  }
}

async function cmdPair() {
  const { path: cfgPath, config } = loadConfig();
  const rawConfig = JSON.parse(readFileSync(cfgPath, 'utf8'));
  const ttlSec = Number(parseFlag(restArgs, '--ttl', '120')) || 120;
  const labelArg = parseFlag(restArgs, '--label', '');
  const roleArg = parseFlag(restArgs, '--role', 'owner') === 'readonly' ? 'readonly' : 'owner';
  const requirePki = restArgs.includes('--require-pki');

  const radio = new OffGridHttpAdapter(config.radio);
  const initialState = await radio.fetchState();
  let lastSeqId = (initialState?.messages || []).reduce((mx, m) => Math.max(mx, Number(m.seqId || 0)), 0);

  const session = new PairingSession({ ttlSec });
  console.log('\n╔══════════════════════════════════════════════════════════╗');
  console.log('║         Omarchy Mesh Bridge — Secure Device Pair         ║');
  console.log('╚══════════════════════════════════════════════════════════╝');
  console.log(`  Radio:     ${config.radio.baseUrl}`);
  console.log(`  Role:      ${roleArg}${requirePki ? ' (PKI required)' : ''}`);
  console.log(`  Window:    ${session.remainingSec()}s (single-use, aborts after 3 bad codes)`);
  console.log('\n  From your T-Deck or phone, send a DIRECT MESSAGE to your home gateway:\n');
  console.log(`      PAIR ${session.code}\n`);
  console.log('  Waiting for pairing DM (Ctrl+C to cancel)...');

  let matched = null;
  while (session.isOpen()) {
    await new Promise(r => setTimeout(r, 1000));
    let st;
    try {
      st = await radio.fetchState();
    } catch (err) {
      console.error(`  [poll warning] ${err.message}`);
      continue;
    }
    const fresh = (st?.messages || [])
      .filter(m => Number(m.seqId || 0) > lastSeqId)
      .sort((a, b) => Number(a.seqId || 0) - Number(b.seqId || 0));

    for (const msg of fresh) {
      lastSeqId = Math.max(lastSeqId, Number(msg.seqId || 0));
      const res = session.inspectMessage(msg);
      if (res.matched) {
        matched = res.candidate;
        break;
      }
      if (res.reason === 'bad_code') {
        console.log(`  [warn] Rejected invalid pairing code from ${formatNodeIdHex(msg.peerNodeId)} (${session.wrongAttempts}/${session.maxWrongAttempts})`);
      } else if (res.reason === 'aborted_too_many_bad_codes') {
        console.error('\nPairing ABORTED: 3 invalid pairing codes received.');
        process.exit(1);
      }
    }
    if (matched) break;
  }

  if (!matched) {
    console.error('\nPairing window EXPIRED with no valid pairing DM received.');
    process.exit(1);
  }

  const protoLabel = matched.protocol === 0 ? 'MeshCore' : matched.protocol === 1 ? 'Meshtastic' : `proto:${matched.protocol}`;
  console.log('\nIncoming pairing request verified:');
  console.log(`  Node ID:   ${matched.nodeIdHex} (${matched.nodeId})`);
  console.log(`  Sender:    ${matched.sender || '(unknown)'}`);
  console.log(`  Protocol:  ${protoLabel} · PKI encrypted: ${matched.pki ? 'yes' : 'no'}`);
  console.log(`  Signal:    RSSI ${matched.rssi ?? '?'} dBm · SNR ${matched.snr ?? '?'} dB · ${matched.hops ?? '?'} hop(s)`);

  const rl = createInterface({ input: stdin, output: stdout });
  try {
    const ans = (await rl.question('\nApprove and pin this device? [y/N]: ')).trim().toLowerCase();
    if (ans !== 'y' && ans !== 'yes') {
      console.log('Pairing rejected. No changes written.');
      await radio.sendDirectMessage(matched.nodeId, 'Pairing rejected by host operator.').catch(() => {});
      return;
    }
    const chosenLabel = labelArg || (await rl.question(`Device label [${matched.sender || matched.nodeIdHex}]: `)).trim() || matched.sender || matched.nodeIdHex;

    const committed = commitPairedPeer(rawConfig, matched, { label: chosenLabel, role: roleArg, requirePki });
    saveSecureJson(cfgPath, committed.config);

    // Send non-secret confirmation back over LoRa (TOTP secret NEVER touches RF!)
    await radio.sendDirectMessage(
      matched.nodeId,
      `Paired ${matched.nodeIdHex} (${chosenLabel}, ${roleArg}). Scan TOTP on host, then send '<totp> status'.`,
    ).catch(err => console.error(`  [warn] could not send LoRa confirm: ${err.message}`));

    console.log(`\nPaired ${matched.nodeIdHex} (${chosenLabel}) [${roleArg}] — saved to ${cfgPath} (chmod 0600).`);
    console.log('Running daemon will hot-reload automatically within ~1.5s.');
    console.log('\nPer-device TOTP Secret (NEVER transmitted over LoRa — add to your authenticator app):');
    console.log(`  Secret:  ${committed.totpSecret}`);
    console.log(`  URI:     ${committed.otpauthUri}\n`);
    tryPrintQr(committed.otpauthUri);
  } finally {
    rl.close();
  }
}

function cmdDevices() {
  const { path: cfgPath, config } = loadConfig();
  console.log(`Paired devices (${cfgPath}):\n`);
  if (!config.security.allowedPeers.length) {
    console.log('  (none paired yet — run: omarchy-mesh-bridge pair)');
    return;
  }
  for (const p of config.security.allowedPeers) {
    const keyMode = p.totpSecret ? 'per-device TOTP' : 'global TOTP';
    console.log(`  ${p.nodeIdHex}  ${p.label.padEnd(20)}  role=${p.role.padEnd(8)}  ${keyMode}${p.pairedAt ? `  paired=${p.pairedAt.slice(0, 10)}` : ''}`);
  }
}

function cmdRevoke() {
  const target = restArgs[0];
  if (!target) {
    console.error('Usage: omarchy-mesh-bridge revoke <!nodeId>');
    process.exit(1);
  }
  const { path: cfgPath } = loadConfig();
  const rawConfig = JSON.parse(readFileSync(cfgPath, 'utf8'));
  const res = revokePairedPeer(rawConfig, target);
  if (res.removedCount === 0) {
    console.error(`No paired device found matching '${target}'.`);
    process.exit(1);
  }
  saveSecureJson(cfgPath, res.config);
  console.log(`Revoked ${formatNodeIdHex(parseNodeId(target))} and wiped its TOTP key from ${cfgPath}.`);
  console.log('Running daemon will drop all traffic from this device on its next poll.');
}

function cmdTotp() {
  const { config } = loadConfig();
  const targetArg = restArgs[0];
  let secret = config.security.totpSecret;
  let who = 'global';
  if (targetArg) {
    const targetId = parseNodeId(targetArg);
    const peer = config.security.allowedPeers.find(p => p.nodeId === targetId);
    if (!peer) throw new Error(`Paired peer '${targetArg}' not found`);
    secret = peer.totpSecret || secret;
    who = `${peer.label} (${peer.nodeIdHex})`;
  } else if (config.security.allowedPeers.length > 0) {
    const first = config.security.allowedPeers[0];
    if (first.totpSecret) {
      secret = first.totpSecret;
      who = `${first.label} (${first.nodeIdHex})`;
    }
  }
  if (!secret) throw new Error('No TOTP secret configured yet. Run: omarchy-mesh-bridge pair');
  const { code } = totpCode(secret);
  const rem = 30 - (Math.floor(Date.now() / 1000) % 30);
  console.log(`${code}  (valid ${rem}s · ${who})`);
}

async function cmdTest() {
  const { path, config } = loadConfig();
  console.log(`Config: ${path} (${config.security.allowedPeers.length} paired device(s))`);
  const radio = new OffGridHttpAdapter(config.radio);
  try {
    const st = await radio.fetchState();
    console.log(`Radio OK (${config.radio.baseUrl}): protocol=${st.activeProtocol}, peers=${st.peers?.length ?? 0}, msgs=${st.messages?.length ?? 0}`);
  } catch (err) {
    console.error(`Radio FAIL (${config.radio.baseUrl}): ${err.message}`);
  }
  if (config.modc.enabled) {
    const modc = new ModcClient(config.modc);
    try {
      const ver = await modc.ping();
      console.log(`MODC OK (${config.modc.baseUrl}): ${ver?.name || ver?.version || 'online'}`);
    } catch (err) {
      console.error(`MODC FAIL (${config.modc.baseUrl}): ${err.message}`);
    }
  }
}

function cmdRun() {
  const { path: cfgPath, config } = loadConfig();
  const radio = new OffGridHttpAdapter(config.radio);
  const handlers = [];
  if (config.modc.enabled) handlers.push(createModcHandler(new ModcClient(config.modc)));
  if (config.omarchy.enabled) handlers.push(createOmarchyHandler(config.omarchy));

  const daemon = new BridgeDaemon({ config, configPath: cfgPath, radio, handlers });
  daemon.start();
  const shutdown = () => {
    daemon.stop();
    process.exit(0);
  };
  process.on('SIGINT', shutdown);
  process.on('SIGTERM', shutdown);
}

function printHelp() {
  console.log(`omarchy-mesh-bridge — Zero-trust Off-Grid LoRa bridge for MODC & Omarchy

Usage:
  omarchy-mesh-bridge init                          Guided initial setup (chmod 0600 config)
  omarchy-mesh-bridge pair [--label X] [--ttl 120]  Open timed LoRa DM pairing window
                           [--role owner|readonly]  (generates per-device TOTP locally)
  omarchy-mesh-bridge devices                       List paired LoRa devices & roles
  omarchy-mesh-bridge revoke <!nodeId>              Revoke a lost/stolen device immediately
  omarchy-mesh-bridge totp [!nodeId]                Print current 6-digit TOTP code
  omarchy-mesh-bridge test                          Verify radio & local MODC connectivity
  omarchy-mesh-bridge run                           Start bridge daemon (hot-reloads config)
`);
}

switch (cmd) {
  case 'init': await cmdInit(); break;
  case 'pair': await cmdPair(); break;
  case 'devices': cmdDevices(); break;
  case 'revoke': cmdRevoke(); break;
  case 'totp': cmdTotp(); break;
  case 'test': await cmdTest(); break;
  case 'run': cmdRun(); break;
  default: printHelp(); break;
}
