/**
 * Split text into UTF-8 byte-bounded LoRa packets on clean word boundaries.
 */
export function splitLoraReply(text, maxBytes = 154, maxChunks = 2) {
  const clean = String(text ?? '')
    .replace(/\r\n?/g, '\n')
    .replace(/[ \t]+/g, ' ')
    .replace(/\n+/g, ' · ')
    .trim();
  if (!clean) return [];

  if (Buffer.byteLength(clean, 'utf8') <= maxBytes) return [clean];

  const chunks = [];
  const words = clean.split(' ');
  let current = '';

  for (const word of words) {
    const candidate = current ? `${current} ${word}` : word;
    if (Buffer.byteLength(candidate, 'utf8') <= maxBytes) {
      current = candidate;
      continue;
    }
    if (current) {
      chunks.push(current);
      if (chunks.length >= maxChunks) break;
      current = '';
    }
    if (Buffer.byteLength(word, 'utf8') <= maxBytes) {
      current = word;
    } else {
      // Hard-trim an overlong single token safely on char boundary
      let trimmed = '';
      for (const ch of word) {
        if (Buffer.byteLength(trimmed + ch, 'utf8') > maxBytes - 3) break;
        trimmed += ch;
      }
      chunks.push(trimmed + '...');
      if (chunks.length >= maxChunks) break;
    }
  }

  if (current && chunks.length < maxChunks) {
    chunks.push(current);
  }

  // If input was longer than maxChunks packets, append clean ellipsis to the last chunk
  const joinedLen = chunks.join(' ').length;
  if (joinedLen < clean.length && chunks.length === maxChunks) {
    let last = chunks[chunks.length - 1];
    while (Buffer.byteLength(last + '...', 'utf8') > maxBytes && last.length > 1) {
      last = last.slice(0, -1).trimEnd();
    }
    chunks[chunks.length - 1] = last.endsWith('...') ? last : last + '...';
  }

  return chunks;
}

export function fmtBytesGiB(bytes) {
  const n = Number(bytes);
  if (!Number.isFinite(n) || n < 0) return '?';
  return `${(n / (1024 ** 3)).toFixed(n >= 10 * 1024 ** 3 ? 0 : 1)}G`;
}

export function fmtUptime(sec) {
  const s = Math.max(0, Math.floor(Number(sec) || 0));
  const d = Math.floor(s / 86400);
  const h = Math.floor((s % 86400) / 3600);
  const m = Math.floor((s % 3600) / 60);
  if (d > 0) return `${d}d${h}h`;
  if (h > 0) return `${h}h${m}m`;
  return `${m}m`;
}
