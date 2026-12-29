import { appendFileSync, existsSync, mkdirSync, readFileSync, statSync } from 'node:fs';
import { dirname } from 'node:path';
import { AuthGate } from './auth.mjs';
import { formatNodeIdHex, loadConfig, saveSecureJson } from './config.mjs';
import { splitLoraReply } from './formatter.mjs';
import { parseCommandMessage } from './parser.mjs';

export class BridgeDaemon {
  constructor({ config, configPath = null, radio, handlers, nowFn = () => Date.now(), logger = console }) {
    this.config = config;
    this.configPath = configPath;
    this.configMtimeMs = this.readConfigMtime();
    this.radio = radio;
    this.handlers = handlers;
    this.now = nowFn;
    this.logger = logger;
    this.state = this.loadState();
    this.auth = new AuthGate(config.security, this.state.auth || {}, nowFn);
    this.lastSeqId = Number(this.state.lastSeqId || 0);
    this.seeded = Boolean(this.state.seeded);
    this.timer = null;
    this.polling = false;
  }

  readConfigMtime() {
    if (!this.configPath || !existsSync(this.configPath)) return 0;
    try { return statSync(this.configPath).mtimeMs; } catch { return 0; }
  }

  reloadSecurityIfChanged() {
    if (!this.configPath) return false;
    const mtime = this.readConfigMtime();
    if (!mtime || mtime === this.configMtimeMs) return false;
    try {
      const { config: nextCfg } = loadConfig(this.configPath);
      const preserved = this.auth.exportState();
      this.config = nextCfg;
      this.auth = new AuthGate(nextCfg.security, preserved, this.now);
      this.configMtimeMs = mtime;
      this.audit({ outcome: 'config_reloaded', peers: nextCfg.security.allowedPeers.length });
      this.logger.log(`[bridge] Reloaded security config (${nextCfg.security.allowedPeers.length} paired peer(s))`);
      return true;
    } catch (err) {
      this.logger.error('[bridge] config reload failed (keeping prior config):', err.message);
      return false;
    }
  }

  loadState() {
    if (!this.config.stateFile || !existsSync(this.config.stateFile)) return {};
    try {
      return JSON.parse(readFileSync(this.config.stateFile, 'utf8'));
    } catch {
      return {};
    }
  }

  persistState() {
    if (!this.config.stateFile) return;
    saveSecureJson(this.config.stateFile, {
      seeded: this.seeded,
      lastSeqId: this.lastSeqId,
      auth: this.auth.exportState(),
      updatedAt: new Date(this.now()).toISOString(),
    });
  }

  audit(event) {
    const line = JSON.stringify({ ts: new Date(this.now()).toISOString(), ...event });
    if (this.config.auditLogFile) {
      try {
        mkdirSync(dirname(this.config.auditLogFile), { recursive: true, mode: 0o700 });
        appendFileSync(this.config.auditLogFile, line + '\n', { mode: 0o600 });
      } catch (err) {
        this.logger.error('[audit] write failed:', err.message);
      }
    }
  }

  resolveAction(parsed) {
    if (parsed.verb === 'help') {
      return {
        tier: 'read',
        summary: 'help',
        run: async () => 'Cmds (<6-digit-totp> <cmd>): status, apps, app restart <id>, vms, vm start <id>, storage, backups, swarm, omarchy session|lock|notify|run <task>',
      };
    }
    for (const h of this.handlers) {
      const action = h.resolve(parsed);
      if (action) return { ...action, handlerName: h.name };
    }
    return null;
  }

  async sendReply(peerNodeId, text) {
    const chunks = splitLoraReply(text, this.config.radio.maxReplyBytes, this.config.radio.maxReplyChunks);
    for (const chunk of chunks) {
      await this.radio.sendDirectMessage(peerNodeId, chunk);
    }
    return chunks;
  }

  async processMessage(msg) {
    const env = this.auth.checkEnvelope(msg);
    if (!env.ok) {
      this.audit({
        outcome: 'drop',
        reason: env.reason,
        seqId: msg?.seqId,
        peer: msg?.peerNodeId ? formatNodeIdHex(msg.peerNodeId) : null,
        isChannel: Boolean(msg?.isChannel),
      });
      return { handled: false, reason: env.reason };
    }

    const peerId = Number(msg.peerNodeId) >>> 0;
    const parsed = parseCommandMessage(msg.text);
    if (!parsed) return { handled: false, reason: 'empty' };

    // Handle 2-step challenge confirmation / cancellation
    if (parsed.kind === 'confirm' || parsed.kind === 'cancel') {
      const res = this.auth.resolveChallenge(peerId, parsed.nonce, parsed.credential, parsed.kind === 'cancel');
      this.persistState();
      if (!res.ok) {
        this.audit({ outcome: 'deny', reason: res.reason, peer: formatNodeIdHex(peerId), kind: parsed.kind });
        await this.sendReply(peerId, `DENIED: ${res.reason}`);
        return { handled: true, outcome: 'deny', reason: res.reason };
      }
      if (res.cancelled) {
        this.audit({ outcome: 'cancelled', peer: formatNodeIdHex(peerId), summary: res.payload.summary });
        await this.sendReply(peerId, `Cancelled: ${res.payload.summary}`);
        return { handled: true, outcome: 'cancelled' };
      }
      return this.executeAction(peerId, res.payload.action, res.method);
    }

    const action = this.resolveAction(parsed);
    if (!action) {
      this.audit({ outcome: 'unknown_cmd', peer: formatNodeIdHex(peerId), verb: parsed.verb });
      await this.sendReply(peerId, `Unknown cmd '${parsed.verb}'. Send '<totp> help'`);
      return { handled: true, outcome: 'unknown_cmd' };
    }

    const authRes = this.auth.authorizeAction(peerId, action.tier, parsed.totp);
    this.persistState();
    if (!authRes.ok) {
      if (authRes.needsChallenge) {
        const ch = this.auth.createChallenge(peerId, { action, summary: action.summary });
        this.audit({ outcome: 'challenge_issued', peer: formatNodeIdHex(peerId), summary: action.summary });
        await this.sendReply(peerId, `Confirm ${action.summary}? Reply: OK ${ch.nonce} <pin> (${ch.ttlSec}s)`);
        return { handled: true, outcome: 'challenge_issued', nonce: ch.nonce };
      }
      this.audit({ outcome: 'deny', reason: authRes.reason, peer: formatNodeIdHex(peerId), verb: parsed.verb });
      await this.sendReply(peerId, `DENIED: ${authRes.reason}`);
      return { handled: true, outcome: 'deny', reason: authRes.reason };
    }

    return this.executeAction(peerId, action, authRes.method);
  }

  async executeAction(peerId, action, authMethod) {
    try {
      const reply = await action.run();
      this.audit({
        outcome: 'ok',
        authMethod,
        peer: formatNodeIdHex(peerId),
        handler: action.handlerName || 'core',
        summary: action.summary,
      });
      const chunks = await this.sendReply(peerId, reply);
      return { handled: true, outcome: 'ok', chunks };
    } catch (err) {
      const msg = err?.message || 'execution failed';
      this.audit({
        outcome: 'error',
        authMethod,
        peer: formatNodeIdHex(peerId),
        handler: action.handlerName || 'core',
        summary: action.summary,
        error: msg,
      });
      await this.sendReply(peerId, `ERR: ${msg}`);
      return { handled: true, outcome: 'error', error: msg };
    }
  }

  async pollOnce() {
    this.reloadSecurityIfChanged();
    const state = await this.radio.fetchState();
    const msgs = Array.isArray(state?.messages) ? state.messages : [];
    const maxSeq = msgs.reduce((mx, m) => Math.max(mx, Number(m.seqId || 0)), this.lastSeqId);

    // On first boot with no persisted cursor, seed cursor to existing history so old messages never replay!
    if (!this.seeded) {
      this.lastSeqId = maxSeq;
      this.seeded = true;
      this.persistState();
      return { seeded: true, processed: 0 };
    }

    const fresh = msgs
      .filter(m => Number(m.seqId || 0) > this.lastSeqId)
      .sort((a, b) => Number(a.seqId || 0) - Number(b.seqId || 0));

    let processed = 0;
    for (const m of fresh) {
      this.lastSeqId = Math.max(this.lastSeqId, Number(m.seqId || 0));
      this.persistState();
      await this.processMessage(m);
      processed++;
    }
    return { seeded: false, processed };
  }

  start() {
    const tick = async () => {
      if (this.polling) return;
      this.polling = true;
      try {
        await this.pollOnce();
      } catch (err) {
        this.logger.error('[bridge] poll error:', err.message);
      } finally {
        this.polling = false;
      }
    };
    tick();
    this.timer = setInterval(tick, this.config.radio.pollIntervalMs);
    this.logger.log(`[bridge] Listening on ${this.config.radio.baseUrl} (poll ${this.config.radio.pollIntervalMs}ms)`);
  }

  stop() {
    if (this.timer) {
      clearInterval(this.timer);
      this.timer = null;
    }
  }
}
