/**
 * Parse a compact LoRa command string.
 * Supported forms:
 *   "482910 status"
 *   "482910 /app restart jellyfin"
 *   "/status"
 *   "OK 7319" | "OK 7319 1234" | "NO 7319"
 */
export function parseCommandMessage(rawText) {
  const text = String(rawText ?? '').trim();
  if (!text) return null;
  const tokens = text.split(/\s+/);
  if (!tokens.length) return null;

  // 2-step confirmation reply: OK <4-digit-nonce> [pin|totp] or NO <4-digit-nonce>
  const firstUpper = tokens[0].toUpperCase();
  if ((firstUpper === 'OK' || firstUpper === 'NO') && tokens.length >= 2 && /^\d{4}$/.test(tokens[1])) {
    return {
      kind: firstUpper === 'OK' ? 'confirm' : 'cancel',
      nonce: tokens[1],
      credential: tokens[2] || '',
      raw: text,
    };
  }

  let totp = '';
  let idx = 0;
  if (/^\d{6}$/.test(tokens[0]) && tokens.length >= 2) {
    totp = tokens[0];
    idx = 1;
  }

  let verb = tokens[idx].replace(/^\/+/, '').toLowerCase();
  if (!verb) return null;
  const args = tokens.slice(idx + 1);
  return {
    kind: 'command',
    totp,
    verb,
    args,
    argText: args.join(' '),
    raw: text,
  };
}
