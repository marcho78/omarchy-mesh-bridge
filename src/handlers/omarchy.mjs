import { execFile } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { hostname, loadavg, uptime } from 'node:os';
import { promisify } from 'node:util';
import { fmtUptime } from '../formatter.mjs';

const execFileAsync = promisify(execFile);
const SAFE_TASK_RE = /^[a-z0-9][a-z0-9._-]{0,47}$/;

function loadTasksMap(tasksFile) {
  if (!tasksFile || !existsSync(tasksFile)) return {};
  try {
    const parsed = JSON.parse(readFileSync(tasksFile, 'utf8'));
    return parsed?.tasks && typeof parsed.tasks === 'object' ? parsed.tasks : {};
  } catch {
    return {};
  }
}

export function createOmarchyHandler(omarchyConfig, { execImpl = execFileAsync } = {}) {
  return {
    name: 'omarchy',
    resolve(parsed) {
      if (parsed.verb !== 'omarchy') return null;
      const sub = (parsed.args[0] || '').toLowerCase();

      if (!sub || sub === 'session' || sub === 'status') {
        return {
          tier: 'read',
          summary: 'Omarchy host session status',
          run: async () => {
            const load = loadavg()[0].toFixed(2);
            return `Omarchy ${hostname()} · up ${fmtUptime(uptime())} · load ${load}`;
          },
        };
      }

      if (sub === 'lock') {
        if (!omarchyConfig.allowLock) {
          return { tier: 'read', summary: 'lock disabled', run: async () => 'ERR: omarchy lock disabled in config' };
        }
        return {
          tier: 'write',
          summary: 'lock Omarchy session',
          run: async () => {
            await execImpl('loginctl', ['lock-session'], { timeout: 5000, shell: false });
            return `OK: locked ${hostname()}`;
          },
        };
      }

      if (sub === 'notify') {
        if (!omarchyConfig.allowNotify) {
          return { tier: 'read', summary: 'notify disabled', run: async () => 'ERR: omarchy notify disabled in config' };
        }
        const msg = parsed.args.slice(1).join(' ').trim();
        if (!msg) return { tier: 'read', summary: 'notify usage', run: async () => 'Usage: omarchy notify <message>' };
        return {
          tier: 'write',
          summary: 'send Omarchy desktop notification',
          run: async () => {
            await execImpl('notify-send', ['-a', 'Omarchy Mesh Bridge', 'Off-Grid LoRa', msg.slice(0, 140)], {
              timeout: 5000,
              shell: false,
            });
            return 'OK: notification delivered';
          },
        };
      }

      if (sub === 'tasks') {
        return {
          tier: 'read',
          summary: 'list allowlisted Omarchy tasks',
          run: async () => {
            const tasks = Object.keys(loadTasksMap(omarchyConfig.tasksFile));
            return tasks.length ? `Tasks: ${tasks.join(', ')}` : 'Tasks: none registered in tasks.json';
          },
        };
      }

      if (sub === 'run') {
        const taskName = (parsed.args[1] || '').trim().toLowerCase();
        if (!SAFE_TASK_RE.test(taskName)) {
          return { tier: 'read', summary: 'invalid task name', run: async () => 'ERR: invalid task name' };
        }
        const tasks = loadTasksMap(omarchyConfig.tasksFile);
        const def = tasks[taskName];
        if (!def || !Array.isArray(def.exec) || def.exec.length === 0) {
          return { tier: 'read', summary: 'unknown task', run: async () => `ERR: unknown task '${taskName}'` };
        }
        const tier = def.tier === 'read' ? 'read' : 'write';
        return {
          tier,
          summary: `omarchy run ${taskName}`,
          run: async () => {
            const [bin, ...argv] = def.exec.map(String);
            const timeout = Math.min(30_000, Math.max(1000, Number(def.timeoutMs || 10_000)));
            const { stdout, stderr } = await execImpl(bin, argv, { timeout, shell: false, maxBuffer: 64 * 1024 });
            const out = (stdout || stderr || 'done').trim().replace(/\s+/g, ' ');
            return `OK(${taskName}): ${out}`;
          },
        };
      }

      return {
        tier: 'read',
        summary: 'omarchy usage',
        run: async () => 'Usage: omarchy session|lock|notify <msg>|tasks|run <task>',
      };
    },
  };
}
