import { randomBytes, timingSafeEqual } from 'node:crypto';
import { formatNodeIdHex, parseNodeId } from './config.mjs';
import { buildTotpUri, generateTotpSecret } from './totp.mjs';

// Unambiguous human-typable alphabet (32 chars -> 5 bits/char, 8 chars = 40 bits entropy)
const PAIR_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

export function generatePairingCode() {
  const bytes = randomBytes(8);
  let raw = '';
  for (let i = 0; i < 8; i++) {
    raw += PAIR_ALPHABET[bytes[i] & 31];
  }
  return `${raw.slice(0, 4)}-${raw.slice(4)}`;
}

export function normalizePairingCode(input) {
  return String(input ?? '').toUpperCase().replace(/[^A-Z2-9]/g, '');
}

/**
 * Timed, single-use, brute-force-limited pairing window.
 * Only accepts Direct Messages of the form: "PAIR XXXX-XXXX" (or "/pair XXXXXXXX").
 * Pairing secrets/TOTP keys are NEVER transmitted over RF.
 */
export class PairingSession {
  constructor({ ttlSec = 120, maxWrongAttempts = 3, nowFn = () => Date.now(), code = generatePairingCode() } = {}) {
    this.code = code;
    this.normalizedCode = normalizePairingCode(code);
    this.now = nowFn;
    this.createdAt = nowFn();
    this.expiresAt = this.createdAt + Math.max(30, Math.min(600, ttlSec)) * 1000;
    this.maxWrongAttempts = Math.max(1, maxWrongAttempts);
    this.wrongAttempts = 0;
    this.closed = false;
    this.closeReason = null;
  }

  remainingSec() {
    if (this.closed) return 0;
    return Math.max(0, Math.ceil((this.expiresAt - this.now()) / 1000));
  }

  isOpen() {
    if (this.closed) return false;
    if (this.now() >= this.expiresAt) {
      this.closed = true;
      this.closeReason = 'expired';
      return false;
    }
    return true;
  }

  /**
   * Inspect an inbound message during an active pairing window.
   * Returns { matched: true, candidate } or { matched: false, reason }.
   */
  inspectMessage(msg) {
    if (!this.isOpen()) return { matched: false, reason: this.closeReason || 'closed' };
    if (!msg || msg.outgoing || msg.isChannel) return { matched: false, reason: 'ignored' };

    const text = String(msg.text ?? '').trim();
    const m = text.match(/^\/?pair\s+([a-zA-Z0-9-]{6,16})$/i);
    if (!m) return { matched: false, reason: 'not_pair_cmd' };

    const supplied = normalizePairingCode(m[1]);
    const a = Buffer.from(this.normalizedCode, 'utf8');
    const b = Buffer.from(supplied, 'utf8');
    const ok = a.length === b.length && timingSafeEqual(a, b);

    if (!ok) {
      this.wrongAttempts++;
      if (this.wrongAttempts >= this.maxWrongAttempts) {
        this.closed = true;
        this.closeReason = 'aborted_too_many_bad_codes';
        return { matched: false, reason: 'aborted_too_many_bad_codes' };
      }
      return { matched: false, reason: 'bad_code' };
    }

    const nodeId = parseNodeId(msg.peerNodeId);
    if (nodeId === null) return { matched: false, reason: 'invalid_node_id' };

    // Single-use: immediately close window on match!
    this.closed = true;
    this.closeReason = 'matched';
    return {
      matched: true,
      candidate: {
        nodeId,
        nodeIdHex: formatNodeIdHex(nodeId),
        sender: String(msg.sender || ''),
        protocol: Number(msg.protocol ?? 0),
        pki: Boolean(msg.pki),
        rssi: msg.rssi ?? null,
        snr: msg.snr ?? null,
        hops: msg.hops ?? null,
      },
    };
  }
}

/**
 * Add or re-pair a verified peer into raw config with a unique per-device TOTP secret.
 * Never returns or sends secrets over LoRa; caller prints totpSecret / otpauthUri locally only.
 */
export function commitPairedPeer(rawConfig, candidate, { label, role = 'owner', requirePki = false, nowIso = new Date().toISOString() } = {}) {
  const safeRole = role === 'readonly' ? 'readonly' : 'owner';
  const peerLabel = String(label || candidate.sender || candidate.nodeIdHex).trim();
  const totpSecret = generateTotpSecret();
  const peers = Array.isArray(rawConfig.security?.allowedPeers) ? [...rawConfig.security.allowedPeers] : [];

  const nextEntry = {
    nodeId: candidate.nodeId >>> 0,
    nodeIdHex: candidate.nodeIdHex,
    label: peerLabel,
    role: safeRole,
    totpSecret,
    requirePki: Boolean(requirePki),
    pairedAt: nowIso,
  };

  const idx = peers.findIndex(p => parseNodeId(typeof p === 'object' ? p.nodeId : p) === (candidate.nodeId >>> 0));
  if (idx >= 0) peers[idx] = nextEntry;
  else peers.push(nextEntry);

  const updatedConfig = {
    ...rawConfig,
    security: {
      ...(rawConfig.security || {}),
      allowedPeers: peers,
    },
  };

  return {
    config: updatedConfig,
    peer: nextEntry,
    totpSecret,
    otpauthUri: buildTotpUri({ secret: totpSecret, account: `${peerLabel} (${candidate.nodeIdHex})` }),
  };
}

export function revokePairedPeer(rawConfig, nodeIdInput) {
  const target = parseNodeId(nodeIdInput);
  if (target === null) throw new Error(`Invalid node ID '${nodeIdInput}'`);
  const peers = Array.isArray(rawConfig.security?.allowedPeers) ? rawConfig.security.allowedPeers : [];
  const removed = [];
  const kept = [];
  for (const p of peers) {
    const id = parseNodeId(typeof p === 'object' ? p.nodeId : p);
    if (id === target) removed.push(p);
    else kept.push(p);
  }
  return {
    removedCount: removed.length,
    removed,
    config: {
      ...rawConfig,
      security: {
        ...(rawConfig.security || {}),
        allowedPeers: kept,
      },
    },
  };
}
