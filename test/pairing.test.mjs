import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { mkdtempSync, rmSync, utimesSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { AuthGate } from '../src/auth.mjs';
import { normalizeConfig, saveSecureJson } from '../src/config.mjs';
import { BridgeDaemon } from '../src/daemon.mjs';
import { createModcHandler } from '../src/handlers/modc.mjs';
import { ModcClient } from '../src/modc-client.mjs';
import {
  PairingSession,
  commitPairedPeer,
  generatePairingCode,
  revokePairedPeer,
} from '../src/pairing.mjs';
import { OffGridHttpAdapter } from '../src/radio/offgrid-http.mjs';
import { totpCode } from '../src/totp.mjs';

const PEER_A = 0x20edcf8f;
const PEER_B = 0x14dc7ecb;

test('generatePairingCode creates unambiguous XXXX-XXXX codes', () => {
  const seen = new Set();
  for (let i = 0; i < 20; i++) {
    const c = generatePairingCode();
    assert.match(c, /^[A-HJ-NP-Z2-9]{4}-[A-HJ-NP-Z2-9]{4}$/);
    seen.add(c);
  }
  assert.equal(seen.size, 20);
});

test('PairingSession enforces DM-only, single-use match, expiry, and 3-attempt brute-force abort', () => {
  let clock = 1_700_000_000_000;
  const s1 = new PairingSession({ ttlSec: 120, maxWrongAttempts: 3, nowFn: () => clock, code: 'K7M9-P4X2' });

  // Public channel PAIR is ignored completely (does not match)
  assert.equal(s1.inspectMessage({ isChannel: true, outgoing: false, peerNodeId: PEER_A, text: 'PAIR K7M9-P4X2' }).matched, false);
  assert.equal(s1.isOpen(), true);

  // Valid DM matches even without dash & lowercase, and immediately closes session (single-use)
  const hit = s1.inspectMessage({ isChannel: false, outgoing: false, peerNodeId: PEER_A, sender: 'Marcho', protocol: 1, pki: true, rssi: -60, snr: 11.5, hops: 0, text: 'pair k7m9p4x2' });
  assert.equal(hit.matched, true);
  assert.equal(hit.candidate.nodeIdHex, '!20edcf8f');
  assert.equal(hit.candidate.hops, 0);
  assert.equal(s1.isOpen(), false);
  assert.equal(s1.inspectMessage({ isChannel: false, outgoing: false, peerNodeId: PEER_B, text: 'PAIR K7M9-P4X2' }).matched, false);

  // Brute-force auto-abort after 3 wrong guesses
  const s2 = new PairingSession({ ttlSec: 120, maxWrongAttempts: 3, nowFn: () => clock, code: 'ABCD-2345' });
  assert.equal(s2.inspectMessage({ isChannel: false, outgoing: false, peerNodeId: PEER_B, text: 'PAIR WWWW-1111' }).reason, 'bad_code');
  assert.equal(s2.inspectMessage({ isChannel: false, outgoing: false, peerNodeId: PEER_B, text: 'PAIR WWWW-2222' }).reason, 'bad_code');
  assert.equal(s2.inspectMessage({ isChannel: false, outgoing: false, peerNodeId: PEER_B, text: 'PAIR WWWW-3333' }).reason, 'aborted_too_many_bad_codes');
  assert.equal(s2.isOpen(), false);

  // Expiry enforcement
  const s3 = new PairingSession({ ttlSec: 60, nowFn: () => clock, code: 'EFGH-6789' });
  clock += 61_000;
  assert.equal(s3.isOpen(), false);
  assert.equal(s3.inspectMessage({ isChannel: false, outgoing: false, peerNodeId: PEER_A, text: 'PAIR EFGH-6789' }).reason, 'expired');
});

test('Per-device TOTP isolation, readonly role enforcement, and clean device revocation', () => {
  const clock = 1_700_000_005_000;
  let raw = { security: { requireDm: true, requireTotpForReads: true, allowedPeers: [] } };

  const resA = commitPairedPeer(raw, { nodeId: PEER_A, nodeIdHex: '!20edcf8f', sender: 'T-Deck' }, { label: 'T-Deck', role: 'owner' });
  raw = resA.config;
  const resB = commitPairedPeer(raw, { nodeId: PEER_B, nodeIdHex: '!14dc7ecb', sender: 'Backup' }, { label: 'Backup', role: 'readonly' });
  raw = resB.config;

  assert.notEqual(resA.totpSecret, resB.totpSecret);

  const cfg = normalizeConfig(raw);
  const gate = new AuthGate(cfg.security, {}, () => clock);

  const codeA = totpCode(resA.totpSecret, clock).code;
  const codeB = totpCode(resB.totpSecret, clock).code;

  // Peer A's TOTP cannot authenticate Peer B
  assert.equal(gate.authorizeAction(PEER_B, 'read', codeA).ok, false);
  // Peer B's own TOTP works for read, but is forbidden from write!
  assert.equal(gate.authorizeAction(PEER_B, 'read', codeB).ok, true);
  assert.equal(gate.authorizeAction(PEER_B, 'write', codeB).reason, 'forbidden_readonly_peer');
  // Peer A (owner) can execute write
  assert.equal(gate.authorizeAction(PEER_A, 'write', codeA).ok, true);

  // Revoking Peer B removes only Peer B
  const rev = revokePairedPeer(raw, '!14dc7ecb');
  assert.equal(rev.removedCount, 1);
  const gateAfter = new AuthGate(normalizeConfig(rev.config).security, {}, () => clock);
  assert.equal(gateAfter.checkEnvelope({ isChannel: false, outgoing: false, peerNodeId: PEER_B }).ok, false);
  assert.equal(gateAfter.checkEnvelope({ isChannel: false, outgoing: false, peerNodeId: PEER_A }).ok, true);
});

test('BridgeDaemon hot-reloads config live when a device is paired or revoked', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'omarchy-pair-hotreload-'));
  const cfgPath = join(dir, 'config.json');
  const clock = 1_700_000_005_000;

  const inbox = [];
  const replies = [];
  const radioSrv = http.createServer(async (req, res) => {
    let body = '';
    for await (const c of req) body += c;
    res.writeHead(200, { 'content-type': 'application/json' });
    if (req.url === '/api/v1/mesh/state') {
      return res.end(JSON.stringify({ activeProtocol: 1, revision: inbox.length, peers: [], messages: inbox }));
    }
    replies.push(JSON.parse(body));
    res.end(JSON.stringify({ ok: true }));
  });
  await new Promise(r => radioSrv.listen(0, '127.0.0.1', r));
  const radioUrl = `http://127.0.0.1:${radioSrv.address().port}`;

  const modcSrv = http.createServer((req, res) => {
    res.writeHead(200, { 'content-type': 'application/json' });
    if (req.url.includes('system.version')) return res.end(JSON.stringify({ result: { data: { version: '2.0.0' } } }));
    res.end(JSON.stringify({ result: { data: { uptime: 3600, cpu: { percent: 5 } } } }));
  });
  await new Promise(r => modcSrv.listen(0, '127.0.0.1', r));
  const modcUrl = `http://127.0.0.1:${modcSrv.address().port}`;

  try {
    let rawCfg = {
      radio: { baseUrl: radioUrl },
      security: { requireDm: true, requireTotpForReads: true, allowedPeers: [] },
      modc: { enabled: true, baseUrl: modcUrl, accessToken: 'tok' },
      omarchy: { enabled: false },
      stateFile: join(dir, 'state.json'),
      auditLogFile: join(dir, 'audit.jsonl'),
    };
    saveSecureJson(cfgPath, rawCfg);

    const daemon = new BridgeDaemon({
      config: normalizeConfig(rawCfg),
      configPath: cfgPath,
      radio: new OffGridHttpAdapter({ baseUrl: radioUrl }),
      handlers: [createModcHandler(new ModcClient({ baseUrl: modcUrl, accessToken: 'tok' }))],
      nowFn: () => clock,
    });
    await daemon.pollOnce(); // seed

    // Before pairing: PEER_A is silently dropped
    inbox.push({ seqId: 1, isChannel: false, outgoing: false, peerNodeId: PEER_A, text: '123456 status' });
    await daemon.pollOnce();
    assert.equal(replies.length, 0);

    // Pair PEER_A on disk (bump mtime by +2s so filesystem granularity always detects change)
    const paired = commitPairedPeer(rawCfg, { nodeId: PEER_A, nodeIdHex: '!20edcf8f', sender: 'T-Deck' }, { label: 'T-Deck' });
    rawCfg = paired.config;
    saveSecureJson(cfgPath, rawCfg);
    const t1 = new Date(Date.now() + 2000);
    utimesSync(cfgPath, t1, t1);

    // Next poll hot-reloads config and accepts PEER_A's per-device TOTP!
    const validCode = totpCode(paired.totpSecret, clock).code;
    inbox.push({ seqId: 2, isChannel: false, outgoing: false, peerNodeId: PEER_A, text: `${validCode} status` });
    await daemon.pollOnce();
    assert.equal(replies.length, 1);
    assert.match(replies[0].text, /MODC 2\.0\.0/);

    // Revoke PEER_A on disk -> next poll hot-reloads and silently drops PEER_A!
    rawCfg = revokePairedPeer(rawCfg, '!20edcf8f').config;
    saveSecureJson(cfgPath, rawCfg);
    const t2 = new Date(Date.now() + 4000);
    utimesSync(cfgPath, t2, t2);

    inbox.push({ seqId: 3, isChannel: false, outgoing: false, peerNodeId: PEER_A, text: `${validCode} status` });
    await daemon.pollOnce();
    assert.equal(replies.length, 1); // still 1 — revoked peer dropped silently!
  } finally {
    radioSrv.close();
    modcSrv.close();
    rmSync(dir, { recursive: true, force: true });
  }
});
