import { randomInt, timingSafeEqual } from 'node:crypto';
import { verifyTotpStep } from './totp.mjs';

function safeEqualString(a, b) {
  const ba = Buffer.from(String(a ?? ''), 'utf8');
  const bb = Buffer.from(String(b ?? ''), 'utf8');
  if (ba.length === 0 || ba.length !== bb.length) return false;
  return timingSafeEqual(ba, bb);
}

/**
 * Zero-trust inbound LoRa authenticator with:
 *  - DM-only enforcement
 *  - Pinned peerNodeId allowlist
 *  - RFC 6238 TOTP verification with monotonic step anti-replay
 *  - 2-step one-time challenge nonce for writes without TOTP (clock-drift fallback)
 *  - Exponential/fixed lockout on repeated auth failures
 */
export class AuthGate {
  constructor(securityConfig, initialState = {}, nowFn = () => Date.now()) {
    this.cfg = securityConfig;
    this.now = nowFn;
    this.allowedMap = new Map((securityConfig.allowedPeers || []).map(p => [p.nodeId >>> 0, p]));
    this.lastTotpStepByPeer = { ...(initialState.lastTotpStepByPeer || {}) };
    this.failuresByPeer = { ...(initialState.failuresByPeer || {}) };
    this.lockedUntilByPeer = { ...(initialState.lockedUntilByPeer || {}) };
    this.challenges = new Map();
  }

  exportState() {
    return {
      lastTotpStepByPeer: { ...this.lastTotpStepByPeer },
      failuresByPeer: { ...this.failuresByPeer },
      lockedUntilByPeer: { ...this.lockedUntilByPeer },
    };
  }

  /**
   * Step 1 & 2: Check whether an inbound mesh packet is allowed to talk to the bridge at all.
   * Unapproved traffic is ALWAYS silently dropped (never reply over RF).
   */
  checkEnvelope(msg) {
    if (!msg || msg.outgoing) return { ok: false, silent: true, reason: 'outgoing' };
    if (this.cfg.requireDm && msg.isChannel) {
      return { ok: false, silent: true, reason: 'public_channel_ignored' };
    }
    const peerId = Number(msg.peerNodeId) >>> 0;
    const peer = this.allowedMap.get(peerId);
    if (!peer) {
      return { ok: false, silent: true, reason: 'peer_not_allowlisted' };
    }
    if ((this.cfg.requirePkiWhenAvailable || peer.requirePki) && msg.protocol === 1 && !msg.pki) {
      return { ok: false, silent: true, reason: 'pki_required' };
    }
    const lockedUntil = Number(this.lockedUntilByPeer[peerId] || 0);
    if (lockedUntil > this.now()) {
      const remSec = Math.ceil((lockedUntil - this.now()) / 1000);
      return { ok: false, silent: true, reason: `peer_locked_${remSec}s`, peer };
    }
    return { ok: true, peer };
  }

  recordFailure(peerId) {
    const key = String(peerId >>> 0);
    const count = Number(this.failuresByPeer[key] || 0) + 1;
    this.failuresByPeer[key] = count;
    if (count >= this.cfg.maxFailedAttempts) {
      this.lockedUntilByPeer[key] = this.now() + this.cfg.lockoutSec * 1000;
      this.failuresByPeer[key] = 0;
      return { locked: true, attempts: count };
    }
    return { locked: false, attempts: count };
  }

  clearFailures(peerId) {
    const key = String(peerId >>> 0);
    this.failuresByPeer[key] = 0;
    delete this.lockedUntilByPeer[key];
  }

  secretForPeer(peerId) {
    const peer = this.allowedMap.get(peerId >>> 0);
    return (peer && peer.totpSecret) ? peer.totpSecret : this.cfg.totpSecret;
  }

  roleForPeer(peerId) {
    const peer = this.allowedMap.get(peerId >>> 0);
    return peer?.role === 'readonly' ? 'readonly' : 'owner';
  }

  verifyTotpWithReplayGuard(peerId, token) {
    const secret = this.secretForPeer(peerId);
    if (!secret) return { ok: false, reason: 'totp_not_configured' };
    const matchedStep = verifyTotpStep(secret, token, this.now(), 1);
    if (matchedStep === null) {
      const fail = this.recordFailure(peerId);
      return { ok: false, reason: fail.locked ? 'locked_out' : 'invalid_totp' };
    }
    const key = String(peerId >>> 0);
    const prevStep = Number(this.lastTotpStepByPeer[key] ?? -1);
    if (matchedStep <= prevStep) {
      return { ok: false, reason: 'totp_replay_rejected' };
    }
    this.lastTotpStepByPeer[key] = matchedStep;
    this.clearFailures(peerId);
    return { ok: true, method: 'totp', step: matchedStep };
  }

  authorizeAction(peerId, tier, totpToken) {
    if (tier === 'write' && this.roleForPeer(peerId) === 'readonly') {
      return { ok: false, reason: 'forbidden_readonly_peer' };
    }
    if (tier === 'read' && !this.cfg.requireTotpForReads) {
      return { ok: true, method: 'allowlisted_dm' };
    }
    if (totpToken) {
      return this.verifyTotpWithReplayGuard(peerId, totpToken);
    }
    // No TOTP provided: if this is a mutating action and PIN fallback is configured, require a 2-step challenge
    if (tier === 'write' && this.cfg.pin) {
      return { ok: false, needsChallenge: true, reason: 'challenge_required' };
    }
    return { ok: false, reason: 'totp_required' };
  }

  createChallenge(peerId, payload) {
    this.pruneChallenges();
    const nonce = String(randomInt(1000, 10000));
    const expiresAt = this.now() + this.cfg.challengeTtlSec * 1000;
    this.challenges.set(`${peerId >>> 0}:${nonce}`, {
      peerId: peerId >>> 0,
      nonce,
      expiresAt,
      payload,
    });
    return { nonce, ttlSec: this.cfg.challengeTtlSec };
  }

  resolveChallenge(peerId, nonce, credential, cancel = false) {
    this.pruneChallenges();
    const key = `${peerId >>> 0}:${nonce}`;
    const entry = this.challenges.get(key);
    if (!entry) return { ok: false, reason: 'challenge_not_found_or_expired' };

    if (cancel) {
      this.challenges.delete(key);
      return { ok: true, cancelled: true, payload: entry.payload };
    }

    // Accept either a fresh TOTP code OR the configured static PIN paired with the one-time nonce
    if (credential && /^\d{6}$/.test(credential) && this.secretForPeer(peerId)) {
      const totpRes = this.verifyTotpWithReplayGuard(peerId, credential);
      if (!totpRes.ok) return totpRes;
      this.challenges.delete(key);
      return { ok: true, method: 'challenge+totp', payload: entry.payload };
    }

    if (this.cfg.pin && safeEqualString(credential, this.cfg.pin)) {
      this.challenges.delete(key);
      this.clearFailures(peerId);
      return { ok: true, method: 'challenge+pin', payload: entry.payload };
    }

    const fail = this.recordFailure(peerId);
    return { ok: false, reason: fail.locked ? 'locked_out' : 'invalid_challenge_credential' };
  }

  pruneChallenges() {
    const t = this.now();
    for (const [k, v] of this.challenges.entries()) {
      if (v.expiresAt <= t) this.challenges.delete(k);
    }
  }
}
