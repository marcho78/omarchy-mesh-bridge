import { chmodSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { homedir } from 'node:os';

export const DEFAULT_CONFIG_PATH = join(homedir(), '.config', 'omarchy-mesh-bridge', 'config.json');
export const DEFAULT_TASKS_PATH = join(homedir(), '.config', 'omarchy-mesh-bridge', 'tasks.json');
export const DEFAULT_STATE_PATH = join(homedir(), '.local', 'state', 'omarchy-mesh-bridge', 'state.json');
export const DEFAULT_AUDIT_PATH = join(homedir(), '.local', 'state', 'omarchy-mesh-bridge', 'audit.jsonl');

export function expandHome(p) {
  if (!p) return p;
  if (p === '~') return homedir();
  if (p.startsWith('~/')) return join(homedir(), p.slice(2));
  return p;
}

/**
 * Parse a Meshtastic/Off-Grid OS node ID from hex ("!20edcf8f" or "0x20edcf8f") or uint32 integer.
 */
export function parseNodeId(value) {
  if (typeof value === 'number' && Number.isInteger(value) && value > 0 && value <= 0xffffffff) {
    return value >>> 0;
  }
  const s = String(value ?? '').trim();
  if (/^![0-9a-fA-F]{1,8}$/.test(s)) return parseInt(s.slice(1), 16) >>> 0;
  if (/^0x[0-9a-fA-F]{1,8}$/.test(s)) return parseInt(s.slice(2), 16) >>> 0;
  if (/^\d+$/.test(s)) {
    const n = Number(s);
    if (Number.isInteger(n) && n > 0 && n <= 0xffffffff) return n >>> 0;
  }
  return null;
}

export function formatNodeIdHex(nodeId) {
  return '!' + (Number(nodeId) >>> 0).toString(16).padStart(8, '0');
}

export function normalizeConfig(raw = {}) {
  const allowedPeers = [];
  for (const entry of raw.security?.allowedPeers ?? []) {
    const id = parseNodeId(typeof entry === 'object' ? entry.nodeId : entry);
    if (id !== null) {
      const obj = typeof entry === 'object' && entry !== null ? entry : {};
      allowedPeers.push({
        nodeId: id,
        nodeIdHex: formatNodeIdHex(id),
        label: obj.label ? String(obj.label) : formatNodeIdHex(id),
        role: obj.role === 'readonly' ? 'readonly' : 'owner',
        totpSecret: obj.totpSecret ? String(obj.totpSecret).trim() : '',
        requirePki: Boolean(obj.requirePki),
        pairedAt: obj.pairedAt ? String(obj.pairedAt) : null,
      });
    }
  }
  return {
    radio: {
      adapter: raw.radio?.adapter || 'offgrid-http',
      baseUrl: String(raw.radio?.baseUrl || 'http://192.168.1.154').replace(/\/+$/, ''),
      apiPin: String(raw.radio?.apiPin || ''),
      pollIntervalMs: Math.max(500, Number(raw.radio?.pollIntervalMs || 1500)),
      maxReplyBytes: Math.min(180, Math.max(80, Number(raw.radio?.maxReplyBytes || 154))),
      maxReplyChunks: Math.min(3, Math.max(1, Number(raw.radio?.maxReplyChunks || 2))),
    },
    security: {
      requireDm: raw.security?.requireDm !== false,
      requirePkiWhenAvailable: Boolean(raw.security?.requirePkiWhenAvailable),
      allowedPeers,
      totpSecret: String(raw.security?.totpSecret || '').trim(),
      pin: String(raw.security?.pin || '').trim(),
      requireTotpForReads: raw.security?.requireTotpForReads !== false,
      challengeTtlSec: Math.max(30, Math.min(300, Number(raw.security?.challengeTtlSec || 90))),
      maxFailedAttempts: Math.max(3, Number(raw.security?.maxFailedAttempts || 5)),
      lockoutSec: Math.max(60, Number(raw.security?.lockoutSec || 900)),
    },
    modc: {
      enabled: raw.modc?.enabled !== false,
      baseUrl: String(raw.modc?.baseUrl || 'http://127.0.0.1:2021').replace(/\/+$/, ''),
      deviceToken: String(raw.modc?.deviceToken || '').trim(),
      accessToken: String(raw.modc?.accessToken || '').trim(),
    },
    omarchy: {
      enabled: raw.omarchy?.enabled !== false,
      tasksFile: expandHome(raw.omarchy?.tasksFile || DEFAULT_TASKS_PATH),
      allowLock: raw.omarchy?.allowLock !== false,
      allowNotify: raw.omarchy?.allowNotify !== false,
    },
    stateFile: expandHome(raw.stateFile || DEFAULT_STATE_PATH),
    auditLogFile: expandHome(raw.auditLogFile || DEFAULT_AUDIT_PATH),
  };
}

export function loadConfig(configPath = process.env.OMARCHY_BRIDGE_CONFIG || DEFAULT_CONFIG_PATH) {
  const resolved = expandHome(configPath);
  if (!existsSync(resolved)) {
    throw new Error(`Config not found at ${resolved}. Run: omarchy-mesh-bridge init`);
  }
  const raw = JSON.parse(readFileSync(resolved, 'utf8'));
  return { path: resolved, config: normalizeConfig(raw) };
}

export function saveSecureJson(filePath, data) {
  const resolved = expandHome(filePath);
  mkdirSync(dirname(resolved), { recursive: true, mode: 0o700 });
  writeFileSync(resolved, JSON.stringify(data, null, 2) + '\n', { mode: 0o600 });
  try { chmodSync(resolved, 0o600); } catch {}
  return resolved;
}
