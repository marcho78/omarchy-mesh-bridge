import { fmtBytesGiB, fmtUptime } from '../formatter.mjs';

const SAFE_ID_RE = /^[a-zA-Z0-9._-]{1,64}$/;

function assertId(raw, label) {
  const s = String(raw ?? '').trim();
  if (!SAFE_ID_RE.test(s)) throw new Error(`Invalid ${label}`);
  return s;
}

export function createModcHandler(modcClient) {
  return {
    name: 'modc',
    resolve(parsed) {
      const { verb, args } = parsed;
      switch (verb) {
        case 'status':
          return { tier: 'read', summary: 'MODC system status', run: () => runStatus(modcClient) };
        case 'apps':
          return { tier: 'read', summary: 'list MODC apps', run: () => runAppsList(modcClient) };
        case 'app': {
          const action = (args[0] || '').toLowerCase();
          const appId = args[1];
          if (!['start', 'stop', 'restart'].includes(action) || !appId) {
            return { tier: 'read', summary: 'app usage', run: async () => 'Usage: app start|stop|restart <appId>' };
          }
          const safeId = assertId(appId, 'appId');
          return {
            tier: 'write',
            summary: `app ${action} ${safeId}`,
            run: async () => {
              await modcClient.mutate(`apps.${action}`, { appId: safeId });
              return `OK: app ${safeId} ${action} requested`;
            },
          };
        }
        case 'vms':
        case 'machines':
          return { tier: 'read', summary: 'list MODC VMs', run: () => runMachinesList(modcClient) };
        case 'vm': {
          const action = (args[0] || '').toLowerCase();
          const id = args[1];
          if (!['start', 'stop', 'restart'].includes(action) || !id) {
            return { tier: 'read', summary: 'vm usage', run: async () => 'Usage: vm start|stop|restart <id>' };
          }
          const safeId = assertId(id, 'vm id');
          return {
            tier: 'write',
            summary: `vm ${action} ${safeId}`,
            run: async () => {
              await modcClient.mutate(`machines.${action}`, { id: safeId });
              return `OK: vm ${safeId} ${action} requested`;
            },
          };
        }
        case 'storage':
        case 'pool':
        case 'pools':
          return { tier: 'read', summary: 'MODC storage pools', run: () => runStorage(modcClient) };
        case 'backups':
          return { tier: 'read', summary: 'MODC backup status', run: () => runBackupsStatus(modcClient) };
        case 'backup': {
          const action = (args[0] || '').toLowerCase();
          if (action !== 'run') {
            return { tier: 'read', summary: 'backup usage', run: async () => 'Usage: backups | backup run' };
          }
          return {
            tier: 'write',
            summary: 'trigger MODC backup',
            run: async () => {
              await modcClient.mutate('backups.runNow', {});
              return 'OK: MODC backup started';
            },
          };
        }
        case 'swarm':
          return { tier: 'read', summary: 'list joined Omarchy computers', run: () => runSwarm(modcClient) };
        case 'theme': {
          const slug = args[0];
          if (!slug) {
            return {
              tier: 'read',
              summary: 'list Omarchy themes',
              run: async () => {
                const res = await modcClient.query('omarchy.themes');
                const names = (Array.isArray(res) ? res : res?.themes || []).map(t => t.slug || t.name || t).slice(0, 8);
                return names.length ? `Themes: ${names.join(', ')}` : 'No themes reported';
              },
            };
          }
          const safeSlug = assertId(slug, 'theme slug');
          return {
            tier: 'write',
            summary: `set Omarchy theme ${safeSlug}`,
            run: async () => {
              await modcClient.mutate('omarchy.setTheme', { slug: safeSlug });
              return `OK: theme set to ${safeSlug}`;
            },
          };
        }
        case 'approve':
        case 'reject': {
          const id = args[0];
          if (!id) return { tier: 'read', summary: 'approval usage', run: async () => `Usage: ${verb} <actionId>` };
          const safeId = assertId(id, 'actionId');
          return {
            tier: 'write',
            summary: `assistant.${verb} ${safeId}`,
            run: async () => {
              await modcClient.mutate(`assistant.${verb}`, { id: safeId });
              return `OK: assistant action ${safeId} ${verb === 'approve' ? 'approved' : 'rejected'}`;
            },
          };
        }
        default:
          return null;
      }
    },
  };
}

async function runStatus(modc) {
  const [ver, stats] = await Promise.all([
    modc.ping().catch(() => null),
    modc.query('system.stats'),
  ]);
  const cpuPct = stats?.cpu?.percent ?? stats?.cpu?.usage ?? stats?.cpu;
  const memUsed = stats?.memory?.used;
  const memTotal = stats?.memory?.total;
  const tempC = stats?.temp?.celsius ?? stats?.temp?.main ?? stats?.temp;
  const parts = [`MODC ${ver?.version || 'OK'}`];
  if (stats?.uptime != null) parts.push(`up ${fmtUptime(stats.uptime)}`);
  if (typeof cpuPct === 'number') parts.push(`CPU ${Math.round(cpuPct)}%`);
  if (memUsed != null && memTotal != null) parts.push(`RAM ${fmtBytesGiB(memUsed)}/${fmtBytesGiB(memTotal)}`);
  if (typeof tempC === 'number') parts.push(`${Math.round(tempC)}C`);
  return parts.join(' · ');
}

async function runAppsList(modc) {
  const res = await modc.query('apps.list');
  const list = Array.isArray(res) ? res : res?.apps || [];
  const installed = list.filter(a => a.installed !== false);
  if (!installed.length) return 'Apps: none installed';
  const running = installed.filter(a => a.status === 'running' || a.running === true);
  const names = (running.length ? running : installed).slice(0, 8).map(a => a.id || a.name);
  return `Apps ${running.length}/${installed.length} up: ${names.join(', ')}`;
}

async function runMachinesList(modc) {
  const res = await modc.query('machines.list');
  const list = Array.isArray(res) ? res : res?.machines || [];
  if (!list.length) return 'VMs: none';
  return 'VMs: ' + list.slice(0, 6).map(m => `${m.name || m.id}(${m.state || m.status || '?'})`).join(', ');
}

async function runStorage(modc) {
  const pools = await modc.query('storage.pools').catch(() => null);
  const list = Array.isArray(pools) ? pools : pools?.pools || [];
  if (!list.length) {
    const st = await modc.query('storage.status').catch(() => null);
    return st ? `Storage: ${st.state || st.status || 'OK'}` : 'Storage: no pools';
  }
  return 'Pools: ' + list.slice(0, 4).map(p => `${p.name || p.id}(${p.health || p.state || 'OK'})`).join(', ');
}

async function runBackupsStatus(modc) {
  const st = await modc.query('backups.status');
  if (!st) return 'Backups: unavailable';
  const state = st.state || st.status || (st.enabled ? 'enabled' : 'off');
  const last = st.lastRunAt || st.lastSnapshotAt || '';
  return `Backups: ${state}${last ? ` · last ${String(last).slice(0, 16)}` : ''}`;
}

async function runSwarm(modc) {
  const res = await modc.query('swarm.list');
  const list = Array.isArray(res) ? res : res?.agents || [];
  if (!list.length) return 'Swarm: no joined computers';
  return 'Swarm: ' + list.slice(0, 6).map(a => `${a.name || a.hostname || a.id}(${a.online ? 'on' : 'off'})`).join(', ');
}
