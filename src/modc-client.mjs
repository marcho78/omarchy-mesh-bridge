/**
 * Loopback client for My Own Data Center (MODC) omarchyd (/trpc/<procedure>).
 * Matches omarchyd/rpc.mjs:
 *  - query    -> GET  /trpc/<name>?input=<json>
 *  - mutation -> POST /trpc/<name>  (JSON body)
 *  - auth     -> Authorization: Bearer <accessToken>
 *  - refresh  -> POST /trpc/user.refreshNativeAccess { deviceToken }
 */
export class ModcClient {
  constructor({ baseUrl = 'http://127.0.0.1:2021', deviceToken = '', accessToken = '', fetchImpl = fetch, timeoutMs = 15_000 } = {}) {
    this.baseUrl = String(baseUrl).replace(/\/+$/, '');
    this.deviceToken = deviceToken;
    this.accessToken = accessToken;
    this.fetchImpl = fetchImpl;
    this.timeoutMs = timeoutMs;
  }

  async call(procedure, { kind = 'query', input, publicProc = false, _retried = false } = {}) {
    if (!publicProc && !this.accessToken && this.deviceToken) {
      await this.refreshAccessToken();
    }

    const headers = { Accept: 'application/json' };
    if (!publicProc && this.accessToken) {
      headers.Authorization = `Bearer ${this.accessToken}`;
    }

    let url = `${this.baseUrl}/trpc/${encodeURIComponent(procedure)}`;
    const init = { method: kind === 'query' ? 'GET' : 'POST', headers };

    if (kind === 'query') {
      if (input !== undefined) {
        url += `?input=${encodeURIComponent(JSON.stringify(input))}`;
      }
    } else {
      headers['Content-Type'] = 'application/json';
      init.body = JSON.stringify(input ?? {});
    }

    const ac = new AbortController();
    const timer = setTimeout(() => ac.abort(), this.timeoutMs);
    init.signal = ac.signal;

    let res;
    try {
      res = await this.fetchImpl(url, init);
    } finally {
      clearTimeout(timer);
    }

    if (res.status === 401 && !publicProc && !_retried && this.deviceToken) {
      await this.refreshAccessToken();
      return this.call(procedure, { kind, input, publicProc, _retried: true });
    }

    const text = await res.text();
    let parsed = null;
    try { parsed = text ? JSON.parse(text) : null; } catch {}

    if (!res.ok) {
      const msg = parsed?.error?.message || `MODC HTTP ${res.status}`;
      const err = new Error(msg);
      err.status = res.status;
      err.code = parsed?.error?.data?.code || 'MODC_ERROR';
      throw err;
    }

    return parsed?.result?.data ?? parsed;
  }

  query(procedure, input, opts = {}) {
    return this.call(procedure, { ...opts, kind: 'query', input });
  }

  mutate(procedure, input, opts = {}) {
    return this.call(procedure, { ...opts, kind: 'mutation', input });
  }

  async refreshAccessToken() {
    if (!this.deviceToken) throw new Error('MODC deviceToken not configured');
    const data = await this.mutate('user.refreshNativeAccess', { deviceToken: this.deviceToken }, { publicProc: true });
    const next = data?.accessToken || data?.token || '';
    if (!next) throw new Error('MODC refresh did not return an accessToken');
    this.accessToken = next;
    return next;
  }

  async loginNative({ username, password, totp, deviceName = 'omarchy-mesh-bridge' }) {
    const data = await this.mutate(
      'user.loginNative',
      { username, password, ...(totp ? { totp } : {}), deviceName },
      { publicProc: true },
    );
    if (data?.deviceToken) this.deviceToken = data.deviceToken;
    if (data?.accessToken) this.accessToken = data.accessToken;
    return data;
  }

  async ping() {
    return this.query('system.version', undefined, { publicProc: true });
  }
}
