import { createHmac, randomBytes, timingSafeEqual } from 'node:crypto';

const B32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

export function base32Encode(buf) {
  let bits = 0;
  let value = 0;
  let out = '';
  for (const byte of buf) {
    value = (value << 8) | byte;
    bits += 8;
    while (bits >= 5) {
      out += B32[(value >>> (bits - 5)) & 31];
      bits -= 5;
    }
  }
  if (bits > 0) out += B32[(value << (5 - bits)) & 31];
  return out;
}

export function base32Decode(text) {
  const clean = String(text ?? '').toUpperCase().replace(/[=\s-]/g, '');
  if (!/^[A-Z2-7]{16,128}$/.test(clean)) return null;
  let bits = 0;
  let value = 0;
  const out = [];
  for (const ch of clean) {
    value = (value << 5) | B32.indexOf(ch);
    bits += 5;
    if (bits >= 8) {
      out.push((value >>> (bits - 8)) & 255);
      bits -= 8;
    }
  }
  return Buffer.from(out);
}

export function generateTotpSecret(bytes = 20) {
  return base32Encode(randomBytes(bytes));
}

export function totpCode(secretInput, nowMs = Date.now(), stepOffset = 0) {
  const key = Buffer.isBuffer(secretInput) ? secretInput : base32Decode(secretInput);
  if (!key || key.length < 10) throw new Error('Invalid Base32 TOTP secret');
  const step = Math.floor(nowMs / 30_000) + stepOffset;
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(step));
  const mac = createHmac('sha1', key).update(counter).digest();
  const offset = mac[mac.length - 1] & 0x0f;
  const code = (mac.readUInt32BE(offset) & 0x7fffffff) % 1_000_000;
  return { code: String(code).padStart(6, '0'), step };
}

/**
 * Verify a 6-digit TOTP token within +/- windowSteps (default +/- 1 = 90s clock tolerance).
 * Returns the matched integer time step, or null on mismatch.
 */
export function verifyTotpStep(secretInput, token, nowMs = Date.now(), windowSteps = 1) {
  const clean = String(token ?? '').trim();
  if (!/^\d{6}$/.test(clean)) return null;
  const key = Buffer.isBuffer(secretInput) ? secretInput : base32Decode(secretInput);
  if (!key || key.length < 10) return null;
  const tokenBuf = Buffer.from(clean, 'utf8');
  for (let offset = -windowSteps; offset <= windowSteps; offset++) {
    const { code, step } = totpCode(key, nowMs, offset);
    if (timingSafeEqual(Buffer.from(code, 'utf8'), tokenBuf)) {
      return step;
    }
  }
  return null;
}

export function buildTotpUri({ secret, account = 'operator', issuer = 'OmarchyMeshBridge' }) {
  const label = encodeURIComponent(`${issuer}:${account}`);
  return `otpauth://totp/${label}?secret=${encodeURIComponent(secret)}&issuer=${encodeURIComponent(issuer)}&algorithm=SHA1&digits=6&period=30`;
}
