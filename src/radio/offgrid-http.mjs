/**
 * Radio adapter for Off-Grid OS over LAN HTTP REST API:
 *   - GET  /api/v1/mesh/state
 *   - POST /api/v1/mesh/send  { isChannel: false, peerNodeId, text }
 * Works with both Heltec V3 and LILYGO T-Deck Plus with zero firmware changes.
 */
export class OffGridHttpAdapter {
  constructor({ baseUrl, apiPin = '', fetchImpl = fetch, timeoutMs = 8000 } = {}) {
    this.baseUrl = String(baseUrl || '').replace(/\/+$/, '');
    this.apiPin = apiPin;
    this.fetchImpl = fetchImpl;
    this.timeoutMs = timeoutMs;
    this.lastRevision = -1;
  }

  headers(extra = {}) {
    const h = { Accept: 'application/json', ...extra };
    if (this.apiPin) h['X-Auth-Pin'] = this.apiPin;
    return h;
  }

  async requestJson(path, init = {}) {
    const ac = new AbortController();
    const timer = setTimeout(() => ac.abort(), this.timeoutMs);
    try {
      const res = await this.fetchImpl(`${this.baseUrl}${path}`, {
        ...init,
        headers: this.headers(init.headers),
        signal: ac.signal,
      });
      const text = await res.text();
      let data = null;
      try { data = text ? JSON.parse(text) : null; } catch {}
      if (!res.ok) {
        const msg = data?.error || `Off-Grid OS HTTP ${res.status}`;
        const err = new Error(msg);
        err.status = res.status;
        throw err;
      }
      return data;
    } finally {
      clearTimeout(timer);
    }
  }

  async fetchState() {
    return this.requestJson('/api/v1/mesh/state', { method: 'GET' });
  }

  async sendDirectMessage(peerNodeId, text) {
    return this.requestJson('/api/v1/mesh/send', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        isChannel: false,
        peerNodeId: Number(peerNodeId) >>> 0,
        text: String(text),
      }),
    });
  }
}
