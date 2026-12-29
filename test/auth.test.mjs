import test from 'node:test';
import assert from 'node:assert/strict';
import { AuthGate } from '../src/auth.mjs';
import { base32Decode, base32Encode, generateTotpSecret, totpCode, verifyTotpStep } from '../src/totp.mjs';

const PEER_ID = 0x20edcf8f;
const OTHER_PEER = 0x14dc7ecb;

test('TOTP round-trips Base32 and matches RFC 6238 test vector', () => {
  const secret = generateTotpSecret();
  const decoded = base32Decode(secret);
  assert.equal(base32Encode(decoded), secret);

  // RFC 6238 SHA-1 test vector ("12345678901234567890" at T = 59s -> 94287082 -> last 6 = 287082)
  const rfcKey = Buffer.from('12345678901234567890', 'ascii');
  const { code } = totpCode(rfcKey, 59_000, 0);
  assert.equal(code, '287082');
  assert.equal(verifyTotpStep(rfcKey, '287082', 59_000, 0), 1);
});

test('AuthGate silently drops public channel messages and unlisted peers', () => {
  const gate = new AuthGate({
    requireDm: true,
    allowedPeers: [{ nodeId: PEER_ID, label: 'T-Deck' }],
    totpSecret: generateTotpSecret(),
    maxFailedAttempts: 5,
    lockoutSec: 900,
  });

  assert.deepEqual(gate.checkEnvelope({ isChannel: true, peerNodeId: PEER_ID, outgoing: false }), {
    ok: false, silent: true, reason: 'public_channel_ignored',
  });
  assert.deepEqual(gate.checkEnvelope({ isChannel: false, peerNodeId: OTHER_PEER, outgoing: false }), {
    ok: false, silent: true, reason: 'peer_not_allowlisted',
  });
  assert.deepEqual(gate.checkEnvelope({ isChannel: false, peerNodeId: PEER_ID, outgoing: true }), {
    ok: false, silent: true, reason: 'outgoing',
  });
  assert.equal(gate.checkEnvelope({ isChannel: false, peerNodeId: PEER_ID, outgoing: false }).ok, true);
});

test('AuthGate blocks TOTP replay within the same 30s step and allows next step', () => {
  let clock = 1_700_000_010_000;
  const secret = generateTotpSecret();
  const gate = new AuthGate(
    { requireDm: true, allowedPeers: [{ nodeId: PEER_ID }], totpSecret: secret, requireTotpForReads: true, maxFailedAttempts: 5, lockoutSec: 900 },
    {},
    () => clock,
  );

  const c1 = totpCode(secret, clock).code;
  assert.equal(gate.authorizeAction(PEER_ID, 'read', c1).ok, true);
  // Exact replay 2 seconds later must fail!
  clock += 2_000;
  const replay = gate.authorizeAction(PEER_ID, 'read', c1);
  assert.equal(replay.ok, false);
  assert.equal(replay.reason, 'totp_replay_rejected');

  // Next 30s step succeeds
  clock += 30_000;
  const c2 = totpCode(secret, clock).code;
  assert.equal(gate.authorizeAction(PEER_ID, 'write', c2).ok, true);
});

test('AuthGate locks peer out after maxFailedAttempts and supports 2-step challenge fallback', () => {
  let clock = 1_700_000_000_000;
  const secret = generateTotpSecret();
  const gate = new AuthGate(
    {
      requireDm: true,
      allowedPeers: [{ nodeId: PEER_ID }],
      totpSecret: secret,
      pin: '7741',
      requireTotpForReads: true,
      challengeTtlSec: 90,
      maxFailedAttempts: 3,
      lockoutSec: 600,
    },
    {},
    () => clock,
  );

  // Missing TOTP on write triggers challenge when PIN is configured
  const need = gate.authorizeAction(PEER_ID, 'write', '');
  assert.equal(need.needsChallenge, true);
  const ch = gate.createChallenge(PEER_ID, { summary: 'restart jellyfin' });
  assert.match(ch.nonce, /^\d{4}$/);
  assert.equal(gate.resolveChallenge(PEER_ID, ch.nonce, '7741').ok, true);
  // Same nonce cannot be reused
  assert.equal(gate.resolveChallenge(PEER_ID, ch.nonce, '7741').ok, false);

  // 3 bad TOTPs lock the peer
  assert.equal(gate.authorizeAction(PEER_ID, 'read', '000000').reason, 'invalid_totp');
  assert.equal(gate.authorizeAction(PEER_ID, 'read', '000000').reason, 'invalid_totp');
  assert.equal(gate.authorizeAction(PEER_ID, 'read', '000000').reason, 'locked_out');
  assert.match(gate.checkEnvelope({ isChannel: false, peerNodeId: PEER_ID, outgoing: false }).reason, /^peer_locked_/);

  // Lock expires after lockoutSec
  clock += 601_000;
  assert.equal(gate.checkEnvelope({ isChannel: false, peerNodeId: PEER_ID, outgoing: false }).ok, true);
});
