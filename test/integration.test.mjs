import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { normalizeConfig } from '../src/config.mjs';
import { BridgeDaemon } from '../src/daemon.mjs';
import { createModcHandler } from '../src/handlers/modc.mjs';
import { createOmarchyHandler } from '../src/handlers/omarchy.mjs';
import { ModcClient } from '../src/modc-client.mjs';
import { OffGridHttpAdapter } from '../src/radio/offgrid-http.mjs';
import { generateTotpSecret, totpCode } from '../src/totp.mjs';

function startJsonServer(handler) {
  return new Promise(resolve => {
    const srv = http.createServer(async (req, res) => {
      let body = '';
      for await (const c of req) body += c;
      const result = await handler(req, body);
      res.writeHead(result.status || 200, { 'content-type': 'application/json' });
      res.end(JSON.stringify(result.body ?? {}));
    });
    srv.listen(0, '127.0.0.1', () => {
      const { port } = srv.address();
      resolve({ server: srv, url: `http://127.0.0.1:${port}` });
    });
  });
}

test('End-to-end bridge polls Off-Grid OS HTTP, enforces TOTP/replay/allowlist, executes MODC + Omarchy', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'omarchy-bridge-test-'));
  const tasksFile = join(dir, 'tasks.json');
  writeFileSync(tasksFile, JSON.stringify({
    tasks: {
      'hello-task': { tier: 'read', exec: ['echo', 'omarchy-ready'], timeoutMs: 3000 },
    },
  }));

  const PEER = 0x20edcf8f;
  const STRANGER = 0xdeadbeef;
  const secret = generateTotpSecret();
  let clock = 1_700_000_005_000;

  // Mock Off-Grid OS home radio
  const inbox = [
    { seqId: 1, protocol: 1, isChannel: false, peerNodeId: PEER, outgoing: false, pki: true, text: 'old history msg' },
  ];
  const sentReplies = [];
  const mockRadio = await startJsonServer((req, body) => {
    if (req.url === '/api/v1/mesh/state' && req.method === 'GET') {
      return { body: { activeProtocol: 1, revision: inbox.length, peers: [], messages: inbox } };
    }
    if (req.url === '/api/v1/mesh/send' && req.method === 'POST') {
      sentReplies.push(JSON.parse(body));
      return { body: { ok: true, revision: inbox.length + 1 } };
    }
    return { status: 404, body: { error: 'not found' } };
  });

  // Mock MODC omarchyd (/trpc/) with 401 -> token refresh check
  let accessValid = false;
  const mutated = [];
  const mockModc = await startJsonServer((req, body) => {
    const u = new URL(req.url, 'http://127.0.0.1');
    const proc = u.pathname.replace(/^\/trpc\//, '');
    if (proc === 'system.version') return { body: { result: { data: { version: '1.9.0', name: 'MODC 1.9.0' } } } };
    if (proc === 'user.refreshNativeAccess') {
      const parsed = JSON.parse(body);
      if (parsed.deviceToken !== 'dev-secret-tok') return { status: 401, body: { error: { message: 'Bad deviceToken' } } };
      accessValid = true;
      return { body: { result: { data: { accessToken: 'fresh-access-tok' } } } };
    }
    if (req.headers.authorization !== 'Bearer fresh-access-tok' || !accessValid) {
      return { status: 401, body: { error: { message: 'Invalid token' } } };
    }
    if (proc === 'system.stats') {
      return { body: { result: { data: { uptime: 90061, cpu: { percent: 14.2 }, memory: { used: 18 * 1024 ** 3, total: 64 * 1024 ** 3 }, temp: { celsius: 46 } } } } };
    }
    if (proc === 'apps.restart') {
      mutated.push(JSON.parse(body));
      return { body: { result: { data: { ok: true } } } };
    }
    return { status: 404, body: { error: { message: `Unknown ${proc}` } } };
  });

  try {
    const config = normalizeConfig({
      radio: { baseUrl: mockRadio.url, pollIntervalMs: 1000, maxReplyBytes: 154, maxReplyChunks: 2 },
      security: {
        requireDm: true,
        allowedPeers: [{ nodeId: PEER, label: 'T-Deck' }],
        totpSecret: secret,
        pin: '4321',
        requireTotpForReads: true,
      },
      modc: { enabled: true, baseUrl: mockModc.url, deviceToken: 'dev-secret-tok', accessToken: 'expired-tok' },
      omarchy: { enabled: true, tasksFile },
      stateFile: join(dir, 'state.json'),
      auditLogFile: join(dir, 'audit.jsonl'),
    });

    const radio = new OffGridHttpAdapter(config.radio);
    const modc = new ModcClient(config.modc);
    const execCalls = [];
    const handlers = [
      createModcHandler(modc),
      createOmarchyHandler(config.omarchy, {
        execImpl: async (bin, argv) => {
          execCalls.push([bin, ...argv]);
          return { stdout: 'omarchy-ready\n', stderr: '' };
        },
      }),
    ];
    const daemon = new BridgeDaemon({ config, radio, handlers, nowFn: () => clock });

    // 1. First poll seeds cursor and ignores pre-existing history
    const seed = await daemon.pollOnce();
    assert.equal(seed.seeded, true);
    assert.equal(sentReplies.length, 0);

    // 2. Public channel & stranger DM are silently ignored
    inbox.push({ seqId: 2, protocol: 1, isChannel: true, peerNodeId: PEER, outgoing: false, text: `${totpCode(secret, clock).code} status` });
    inbox.push({ seqId: 3, protocol: 1, isChannel: false, peerNodeId: STRANGER, outgoing: false, text: `${totpCode(secret, clock).code} status` });
    await daemon.pollOnce();
    assert.equal(sentReplies.length, 0);

    // 3. Valid TOTP DM executes MODC status (and transparently refreshes expired accessToken!)
    const code1 = totpCode(secret, clock).code;
    inbox.push({ seqId: 4, protocol: 1, isChannel: false, peerNodeId: PEER, outgoing: false, pki: true, text: `${code1} status` });
    await daemon.pollOnce();
    assert.equal(sentReplies.length, 1);
    assert.equal(sentReplies[0].peerNodeId, PEER);
    assert.equal(sentReplies[0].isChannel, false);
    assert.match(sentReplies[0].text, /MODC 1\.9\.0 · up 1d1h · CPU 14% · RAM 18G\/64G · 46C/);

    // 4. Replaying same code1 is rejected
    inbox.push({ seqId: 5, protocol: 1, isChannel: false, peerNodeId: PEER, outgoing: false, pki: true, text: `${code1} status` });
    await daemon.pollOnce();
    assert.match(sentReplies[1].text, /DENIED: totp_replay_rejected/);

    // 5. Mutating MODC command via 2-step challenge + PIN works without needing next TOTP step
    inbox.push({ seqId: 6, protocol: 1, isChannel: false, peerNodeId: PEER, outgoing: false, pki: true, text: 'app restart jellyfin' });
    await daemon.pollOnce();
    const challengeMsg = sentReplies[2].text;
    const m = challengeMsg.match(/OK (\d{4})/);
    assert.ok(m, `Expected challenge nonce in: ${challengeMsg}`);
    inbox.push({ seqId: 7, protocol: 1, isChannel: false, peerNodeId: PEER, outgoing: false, pki: true, text: `OK ${m[1]} 4321` });
    await daemon.pollOnce();
    assert.deepEqual(mutated, [{ appId: 'jellyfin' }]);
    assert.match(sentReplies[3].text, /OK: app jellyfin restart requested/);

    // 6. Direct Omarchy allowlisted task works on next TOTP window, while unknown tasks are rejected
    clock += 31_000;
    const code2 = totpCode(secret, clock).code;
    inbox.push({ seqId: 8, protocol: 1, isChannel: false, peerNodeId: PEER, outgoing: false, pki: true, text: `${code2} omarchy run hello-task` });
    await daemon.pollOnce();
    assert.deepEqual(execCalls, [['echo', 'omarchy-ready']]);
    assert.match(sentReplies[4].text, /OK\(hello-task\): omarchy-ready/);

    clock += 31_000;
    const code3 = totpCode(secret, clock).code;
    inbox.push({ seqId: 9, protocol: 1, isChannel: false, peerNodeId: PEER, outgoing: false, pki: true, text: `${code3} omarchy run rm-rf-evil` });
    await daemon.pollOnce();
    assert.match(sentReplies[5].text, /ERR: unknown task/);
  } finally {
    mockRadio.server.close();
    mockModc.server.close();
    rmSync(dir, { recursive: true, force: true });
  }
});
