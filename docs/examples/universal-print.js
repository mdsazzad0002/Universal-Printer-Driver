/*!
 * universal-print.js: a small browser client for the Universal Printer API.
 *
 * Drop it next to your page and load it with a plain <script> tag (works from
 * file:// too, no build step):
 *
 *   <script src="universal-print.js"></script>
 *   <script>
 *     const up = new UniversalPrint({ clientId: 'my-pos', clientName: 'My POS' });
 *     await up.print({ route: 'invoice', reference: 'INV-1', content: {...} });
 *   </script>
 *
 * Settings (base URL, token) are saved in localStorage under one key, so the
 * setup page and the POS page share them automatically.
 */
(function (global) {
  'use strict';

  const DEFAULTS = {
    baseUrl: 'http://127.0.0.1:8765',
    clientId: 'my-web-pos',
    clientName: 'My Web POS',
    storageKey: 'universal_print',
    timeoutMs: 8000,
  };

  class UniversalPrintError extends Error {
    constructor(message, status, body) {
      super(message);
      this.name = 'UniversalPrintError';
      this.status = status;   // HTTP status, 0 = app not reachable
      this.body = body;
    }
  }

  class UniversalPrint {
    constructor(options = {}) {
      this.options = { ...DEFAULTS, ...options };
      const saved = this._load();
      this.baseUrl = (saved.baseUrl || this.options.baseUrl).replace(/\/+$/, '');
      this.token = saved.token || null;
    }

    // ---- localStorage ---------------------------------------------------

    _load() {
      try { return JSON.parse(localStorage.getItem(this.options.storageKey)) || {}; }
      catch { return {}; }
    }

    /** Saved settings: { baseUrl, token, routes, ... } plus anything you add. */
    get settings() { return this._load(); }

    /** Merge values into the saved settings (e.g. save({ storeName: 'My Shop' })). */
    save(values) {
      const next = { ...this._load(), ...values };
      localStorage.setItem(this.options.storageKey, JSON.stringify(next));
      if ('baseUrl' in values) this.baseUrl = String(values.baseUrl).replace(/\/+$/, '');
      if ('token' in values) this.token = values.token || null;
      this._changed();
      return next;
    }

    /** Forget the token and everything else saved. */
    reset() {
      localStorage.removeItem(this.options.storageKey);
      this.baseUrl = this.options.baseUrl;
      this.token = null;
      this._changed();
    }

    /** Lets the docs header (layout.js) refresh its connection status. */
    _changed() {
      if (typeof window !== 'undefined' && window.dispatchEvent) {
        window.dispatchEvent(new Event('universal-print:changed'));
      }
    }

    // ---- HTTP -----------------------------------------------------------

    async request(method, path, body) {
      const headers = { 'Content-Type': 'application/json' };
      if (this.token) headers.Authorization = `Bearer ${this.token}`;
      const ctrl = new AbortController();
      const timer = setTimeout(() => ctrl.abort(), this.options.timeoutMs);
      let res;
      try {
        res = await fetch(this.baseUrl + path, {
          method, headers, signal: ctrl.signal,
          body: body === undefined ? undefined : JSON.stringify(body),
        });
      } catch (e) {
        throw new UniversalPrintError(
          `Universal Printer is not reachable at ${this.baseUrl}. Is the app open?`, 0, null);
      } finally {
        clearTimeout(timer);
      }
      const data = await res.json().catch(() => ({}));
      if (res.status === 401 && this.token) {
        // Token was revoked in the app: forget it so the next setup pairs again.
        this.save({ token: null });
      }
      if (!res.ok && res.status !== 207) {
        throw new UniversalPrintError(data.error || `HTTP ${res.status}`, res.status, data);
      }
      return data;
    }

    // ---- API ------------------------------------------------------------

    /** { success, app, version, token_required } */
    ping() { return this.request('GET', '/api/ping'); }

    /** True when this page can print right now (paired, or no token needed). */
    async isReady() {
      const p = await this.ping();
      return !p.token_required || !!this.token;
    }

    /**
     * Pair with the app. `onCode(code)` is called with the 6-digit code to show
     * the user ("Confirm 482913 in Universal Printer"). Resolves with the token.
     */
    async pair(onCode = () => {}) {
      const start = await this.request('POST', '/api/pair', {
        client_id: this.options.clientId, client_name: this.options.clientName,
      });
      onCode(start.code, start);
      const deadline = Date.now() + (start.expires_in || 180) * 1000;
      while (Date.now() < deadline) {
        await new Promise(r => setTimeout(r, 1500));
        const s = await this.request('GET', `/api/pair/${start.pairing_id}`);
        if (s.status === 'approved') { this.save({ token: s.token }); return s.token; }
        if (s.status !== 'pending') throw new UniversalPrintError(`Pairing ${s.status}`, 200, s);
      }
      throw new UniversalPrintError('Pairing expired', 200, null);
    }

    /** Pairs only when the app requires a token and none is saved yet. */
    async connect(onCode) {
      if (!(await this.isReady())) await this.pair(onCode);
      return this;
    }

    config() { return this.request('GET', '/api/config'); }
    printers() { return this.request('GET', '/api/printers'); }
    routes() { return this.request('GET', '/api/routes'); }

    /** Declare print types: [{ key, name, printer_id?, paper_width_mm?, copies? }] */
    syncRoutes(routes, prune = false) { return this.request('PUT', '/api/routes', { routes, prune }); }

    print(job) { return this.request('POST', '/api/print', job); }
    printBatch(jobs) { return this.request('POST', '/api/print/batch', { jobs }); }
    openDrawer(options = {}) { return this.request('POST', '/api/drawer', options); }
    job(jobId) { return this.request('GET', `/api/jobs/${jobId}`); }

    /** Poll a job until it is completed, failed or cancelled. */
    async waitForJob(jobId, { intervalMs = 700, timeoutMs = 30000, onStatus } = {}) {
      const end = Date.now() + timeoutMs;
      for (;;) {
        const j = await this.job(jobId);
        if (onStatus) onStatus(j.status, j);
        if (['completed', 'failed', 'cancelled'].includes(j.status)) return j;
        if (Date.now() > end) return j;
        await new Promise(r => setTimeout(r, intervalMs));
      }
    }
  }

  UniversalPrint.Error = UniversalPrintError;
  global.UniversalPrint = UniversalPrint;
})(typeof window !== 'undefined' ? window : globalThis);
