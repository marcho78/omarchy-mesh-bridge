#!/usr/bin/env node
import { createInterface } from 'node:readline/promises';
import { stdin, stdout } from 'node:process';
import { existsSync, copyFileSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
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
import { OffGridHttpAdapter } from '../src/radio/offgrid-http.mjs';
import { buildTotpUri, generateTotpSecret, totpCode } from '../src/totp.mjs';

const REPO_ROOT = fileURLToPath(new URL('../', import.meta.url));
const cmd = process.argv[2] || 'help';

async function cmdInit() {
  const rl = createInterface({ input: stdin, output: stdout });
  try {
    console.log('\nOmarchy Mesh Bridge — Guided Setup\n');
    const radioUrl = (await rl.question('Home Off-Grid OS radio URL [http://192.168.1.154]: ')).trim() || 'http://192.168.1.154';
    const peerRaw = (await rl.question('Allowed field node ID (e.g. !20edcf8f): ')).trim();
    const peerId = parseNodeId(peerRaw);
    if (!peerId) throw new Error(`Invalid node ID '${peerRaw}'. Use hex like !20edcf8f or uint32.`);
    const peerLabel = (await rl.question('Field device label [My T-Deck Plus]: ')).trim() || 'My T-Deck Plus';
    const modcUrl = (await rl.question('Local MODC omarchyd URL [http://127.0.0.1:2021]: ')).trim() || 'http://127.0.0.1:2021';
    const deviceToken = (await rl.question('MODC deviceToken (leave blank to add later): ')).trim();
    const pin = (await rl.question('Optional challenge fallback PIN (leave blank for TOTP-only): ')).trim();

    const totpSecret = generateTotpSecret();
    const cfg = {
      radio: { adapter: 'offgrid-http', baseUrl: radioUrl, apiPin: '', pollIntervalMs: 1500, maxReplyBytes: 154, maxReplyChunks: 2 },
      security: {
        requireDm: true,
        requirePkiWhenAvailable: false,
        allowedPeers: [{ nodeId: peerId, label: peerLabel }],
        totpSecret,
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

    const uri = buildTotpUri({ secret: totpSecret, account: peerLabel });
    console.log(`\nSaved config (chmod 0600): ${saved}`);
    console.log(`Allowed peer: ${formatNodeIdHex(peerId)} (${peerLabel})`);
    console.log(`\nTOTP Secret (add to your phone authenticator app):\n  ${totpSecret}`);
    console.log(`OTPAuth URI:\n  ${uri}\n`);
  } finally {
    rl.close();
  }
}

function cmdTotp() {
  const { config } = loadConfig();
  const { code } = totpCode(config.security.totpSecret);
  const rem = 30 - (Math.floor(Date.now() / 1000) % 30);
  console.log(`${code}  (valid ${rem}s)`);
}

async function cmdTest() {
  const { path, config } = loadConfig();
  console.log(`Config: ${path}`);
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
  const { config } = loadConfig();
  const radio = new OffGridHttpAdapter(config.radio);
  const handlers = [];
  if (config.modc.enabled) handlers.push(createModcHandler(new ModcClient(config.modc)));
  if (config.omarchy.enabled) handlers.push(createOmarchyHandler(config.omarchy));

  const daemon = new BridgeDaemon({ config, radio, handlers });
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
  omarchy-mesh-bridge init    Interactive setup wizard (creates 0600 config & TOTP secret)
  omarchy-mesh-bridge test    Verify connectivity to home Off-Grid OS radio & local MODC
  omarchy-mesh-bridge totp    Print current 6-digit TOTP code
  omarchy-mesh-bridge run     Start bridge daemon
`);
}

switch (cmd) {
  case 'init': await cmdInit(); break;
  case 'totp': cmdTotp(); break;
  case 'test': await cmdTest(); break;
  case 'run': cmdRun(); break;
  default: printHelp(); break;
}
