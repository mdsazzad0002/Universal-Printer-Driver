/*!
 * layout.js: the shared docs shell for every example page.
 *
 * Adds the header (logo, live connection status), the sidebar that links all
 * pages, previous / next links, copy buttons on code blocks, and small UI
 * helpers (window.UI). A page only needs:
 *
 *   <script src="layout.js" defer></script>
 *   <body data-page="setup"> ...page content... </body>
 */
(function () {
  'use strict';

  // Links are relative to the docs folder (where layout.js lives), so pages
  // in docs/ and docs/examples/ share one menu.
  const ROOT = (document.currentScript && document.currentScript.src || location.href).replace(/[^/]*$/, '');
  const REPO = 'https://github.com/mdsazzad0002/Universal-Printer-Driver';

  const PAGES = [
    { group: 'Start', items: [
      { id: 'home', href: ROOT + 'index.html', title: 'Overview', icon: 'M3 12l9-9 9 9M5 10v10h14V10' },
    ] },
    { group: 'Examples', items: [
      { id: 'quick', href: ROOT + 'examples/01-quick-print.html', title: 'Quick print', tag: 'HTML', icon: 'M13 2L3 14h9l-1 8 10-12h-9l1-8z' },
      { id: 'setup', href: ROOT + 'examples/02-setup-tailwind.html', title: 'Printer setup', tag: 'Tailwind', icon: 'M12 15a3 3 0 100-6 3 3 0 000 6zM19.4 15a1.7 1.7 0 00.3 1.8l.1.1a2 2 0 11-2.8 2.8l-.1-.1a1.7 1.7 0 00-1.8-.3 1.7 1.7 0 00-1 1.5V21a2 2 0 11-4 0v-.1a1.7 1.7 0 00-1.1-1.5 1.7 1.7 0 00-1.8.3l-.1.1a2 2 0 11-2.8-2.8l.1-.1a1.7 1.7 0 00.3-1.8 1.7 1.7 0 00-1.5-1H3a2 2 0 110-4h.1a1.7 1.7 0 001.5-1.1 1.7 1.7 0 00-.3-1.8l-.1-.1a2 2 0 112.8-2.8l.1.1a1.7 1.7 0 001.8.3H9a1.7 1.7 0 001-1.5V3a2 2 0 114 0v.1a1.7 1.7 0 001 1.5 1.7 1.7 0 001.8-.3l.1-.1a2 2 0 112.8 2.8l-.1.1a1.7 1.7 0 00-.3 1.8V9a1.7 1.7 0 001.5 1H21a2 2 0 110 4h-.1a1.7 1.7 0 00-1.5 1z' },
      { id: 'pos', href: ROOT + 'examples/03-pos-checkout-tailwind.html', title: 'POS checkout', tag: 'Tailwind', icon: 'M3 3h2l.4 2M7 13h10l4-8H5.4M7 13L5.4 5M7 13l-2.3 2.3c-.6.6-.2 1.7.7 1.7H17m0 0a2 2 0 100 4 2 2 0 000-4zm-8 2a2 2 0 11-4 0 2 2 0 014 0z' },
      { id: 'labels', href: ROOT + 'examples/04-labels-tailwind.html', title: 'Labels', tag: 'Tailwind', icon: 'M4 6v12M8 6v12M11 6v12M15 6v12M18 6v12M21 6v12' },
      { id: 'vue', href: ROOT + 'examples/05-vue-console.html', title: 'Vue console', tag: 'Vue', icon: 'M2 3h4l6 10 6-10h4L12 21z' },
    ] },
    { group: 'Reference', items: [
      { id: 'sdk', href: ROOT + 'examples/universal-print.js', external: false, title: 'universal-print.js', icon: 'M16 18l6-6-6-6M8 6l-6 6 6 6' },
      { id: 'api', href: `${REPO}/blob/main/docs/API.md`, external: true, title: 'API reference', icon: 'M4 19.5A2.5 2.5 0 016.5 17H20M4 19.5V4.5A2.5 2.5 0 016.5 2H20v20H6.5A2.5 2.5 0 014 19.5z' },
    ] },
  ];
  const FLAT = PAGES.flatMap(g => g.items);
  const STORAGE_KEY = 'universal_print';
  window.UP_LINKS = {
    repo: REPO,
    releases: `${REPO}/releases/latest`,
    download: 'https://portal.likesoftbd.com/downloads',   // app + printer driver downloads
    examples: `${REPO}/tree/main/docs/examples`,
    api: `${REPO}/blob/main/docs/API.md`,
    live: 'https://mdsazzad0002.github.io/Universal-Printer-Driver/',   // GitHub Pages: main branch, /docs folder
  };
  const GITHUB_ICON = '<svg class="size-5" viewBox="0 0 24 24" fill="currentColor"><path d="M12 .5C5.7.5.5 5.7.5 12c0 5.1 3.3 9.4 7.9 10.9.6.1.8-.3.8-.6v-2c-3.2.7-3.9-1.4-3.9-1.4-.5-1.3-1.3-1.7-1.3-1.7-1-.7.1-.7.1-.7 1.2.1 1.8 1.2 1.8 1.2 1 1.8 2.8 1.3 3.5 1 .1-.8.4-1.3.7-1.6-2.6-.3-5.3-1.3-5.3-5.7 0-1.3.5-2.3 1.2-3.1-.1-.3-.5-1.5.1-3.1 0 0 1-.3 3.3 1.2a11.5 11.5 0 016 0C17.3 4.6 18.3 5 18.3 5c.6 1.6.2 2.8.1 3.1.8.8 1.2 1.8 1.2 3.1 0 4.4-2.7 5.4-5.3 5.7.4.4.8 1.1.8 2.2v3.3c0 .3.2.7.8.6A11.5 11.5 0 0023.5 12C23.5 5.7 18.3.5 12 .5z"/></svg>';

  const icon = (d, cls = 'size-4') =>
    `<svg class="${cls}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="${d}"/></svg>`;

  // ---- UI helpers shared by the pages ---------------------------------------
  const UI = {
    esc: s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c])),

    toast(message, ok = true) {
      let t = document.getElementById('up-toast');
      if (!t) {
        t = document.createElement('div');
        t.id = 'up-toast';
        document.body.appendChild(t);
      }
      t.className = 'fixed bottom-5 left-1/2 z-50 -translate-x-1/2 flex items-center gap-2 rounded-xl px-4 py-2.5 text-sm font-medium text-white shadow-xl transition ' +
        (ok ? 'bg-emerald-600' : 'bg-rose-600');
      t.innerHTML = icon(ok ? 'M20 6L9 17l-5-5' : 'M12 9v4m0 4h.01M10.3 3.9L1.8 18a2 2 0 001.7 3h17a2 2 0 001.7-3L13.7 3.9a2 2 0 00-3.4 0z') + `<span>${UI.esc(message)}</span>`;
      clearTimeout(UI._toastTimer);
      UI._toastTimer = setTimeout(() => t.remove(), 3200);
    },

    async copy(text, button) {
      try { await navigator.clipboard.writeText(text); }
      catch {
        const a = document.createElement('textarea');
        a.value = text; document.body.appendChild(a); a.select(); document.execCommand('copy'); a.remove();
      }
      if (button) {
        const old = button.textContent;
        button.textContent = 'Copied';
        setTimeout(() => (button.textContent = old), 1400);
      }
    },
  };
  window.UI = UI;

  // ---- connection status ------------------------------------------------------
  function baseUrl() {
    try { return (JSON.parse(localStorage.getItem(STORAGE_KEY)) || {}).baseUrl || 'http://127.0.0.1:8765'; }
    catch { return 'http://127.0.0.1:8765'; }
  }

  async function checkConnection() {
    const pill = document.getElementById('up-conn');
    if (!pill) return;
    let state = 'offline', label = 'App offline';
    try {
      const ctrl = new AbortController();
      setTimeout(() => ctrl.abort(), 3000);
      const res = await fetch(baseUrl().replace(/\/+$/, '') + '/api/ping', { signal: ctrl.signal });
      const ping = await res.json();
      const saved = JSON.parse(localStorage.getItem(STORAGE_KEY) || '{}');
      if (ping.token_required && !saved.token) { state = 'pair'; label = 'Pairing needed'; }
      else { state = 'online'; label = `Connected · v${ping.version}`; }
    } catch {}
    const styles = {
      online: ['bg-emerald-500/10 text-emerald-700 ring-emerald-500/30 dark:text-emerald-300', 'bg-emerald-500'],
      pair: ['bg-amber-500/10 text-amber-700 ring-amber-500/30 dark:text-amber-300', 'bg-amber-500'],
      offline: ['bg-rose-500/10 text-rose-700 ring-rose-500/30 dark:text-rose-300', 'bg-rose-500'],
    }[state];
    pill.className = 'inline-flex items-center gap-2 rounded-full px-3 py-1 text-xs font-semibold ring-1 transition hover:opacity-80 ' + styles[0];
    pill.innerHTML = `<span class="relative flex size-2">${state === 'online' ? `<span class="absolute inline-flex size-full animate-ping rounded-full ${styles[1]} opacity-60"></span>` : ''}<span class="relative inline-flex size-2 rounded-full ${styles[1]}"></span></span>${label}`;
    pill.title = baseUrl();
  }
  window.addEventListener('universal-print:changed', checkConnection);

  // ---- shell ----------------------------------------------------------------
  function nav(current) {
    return PAGES.map(g => `
      <div class="mb-6">
        <div class="mb-2 px-3 text-[11px] font-semibold uppercase tracking-wider text-slate-400 dark:text-slate-500">${g.group}</div>
        ${g.items.map(p => {
          const active = p.id === current;
          return `<a href="${p.href}" ${p.external ? 'target="_blank" rel="noopener"' : ''} class="group flex items-center gap-3 rounded-xl px-3 py-2 text-sm font-medium transition ${active
            ? 'bg-emerald-50 text-emerald-700 dark:bg-emerald-500/10 dark:text-emerald-300'
            : 'text-slate-600 hover:bg-slate-100 hover:text-slate-900 dark:text-slate-400 dark:hover:bg-slate-800/60 dark:hover:text-white'}">
            <span class="${active ? 'text-emerald-600 dark:text-emerald-400' : 'text-slate-400 group-hover:text-slate-600 dark:group-hover:text-slate-300'}">${icon(p.icon)}</span>
            <span class="grow">${p.title}</span>
            ${p.tag ? `<span class="rounded-md bg-slate-100 px-1.5 py-0.5 text-[10px] font-semibold text-slate-500 dark:bg-slate-800 dark:text-slate-400">${p.tag}</span>` : ''}
          </a>`;
        }).join('')}
      </div>`).join('');
  }

  function pager(current) {
    const pages = FLAT.filter(p => p.href.endsWith('.html') && !p.external);
    const i = pages.findIndex(p => p.id === current);
    if (i < 0) return '';
    const prev = pages[i - 1], next = pages[i + 1];
    const card = (p, dir) => p ? `
      <a href="${p.href}" class="group flex-1 rounded-2xl border border-slate-200 p-4 transition hover:border-emerald-400 hover:shadow-md dark:border-slate-800 dark:hover:border-emerald-600 ${dir === 'next' ? 'text-right' : ''}">
        <div class="text-xs text-slate-500">${dir === 'next' ? 'Next' : 'Previous'}</div>
        <div class="mt-0.5 font-semibold text-slate-800 group-hover:text-emerald-600 dark:text-slate-200 dark:group-hover:text-emerald-400">${dir === 'next' ? '' : '← '}${p.title}${dir === 'next' ? ' →' : ''}</div>
      </a>` : '<div class="flex-1"></div>';
    return `<nav class="mx-auto mt-12 flex max-w-6xl gap-4 px-4 pb-10 sm:px-8">${card(prev, 'prev')}${card(next, 'next')}</nav>`;
  }

  function build() {
    const current = document.body.dataset.page || 'home';
    const content = document.createElement('div');
    content.id = 'up-content';
    while (document.body.firstChild) content.appendChild(document.body.firstChild);

    document.body.classList.add('min-h-screen', 'bg-slate-50', 'text-slate-900', 'antialiased', 'dark:bg-slate-950', 'dark:text-slate-100');
    document.body.innerHTML = `
      <header class="sticky top-0 z-30 border-b border-slate-200/80 bg-white/80 backdrop-blur-lg dark:border-slate-800/80 dark:bg-slate-950/80">
        <div class="flex h-16 items-center gap-3 px-4 sm:px-6">
          <button id="up-menu" class="-ml-1 rounded-lg p-2 text-slate-500 hover:bg-slate-100 lg:hidden dark:hover:bg-slate-800 cursor-pointer" aria-label="Menu">
            ${icon('M4 6h16M4 12h16M4 18h16', 'size-5')}
          </button>
          <a href="${ROOT}index.html" class="flex items-center gap-3">
            <img src="${ROOT}assets/logo.png" alt="Universal Printer" class="size-9 drop-shadow-sm">
            <div class="leading-tight">
              <div class="font-bold tracking-tight">Universal Printer</div>
              <div class="text-xs font-medium text-emerald-600 dark:text-emerald-400">Developer docs</div>
            </div>
          </a>
          <div class="grow"></div>
          <a id="up-conn" href="${ROOT}examples/02-setup-tailwind.html" class="inline-flex items-center gap-2 rounded-full px-3 py-1 text-xs font-semibold ring-1 ring-slate-300 text-slate-500">Checking…</a>
          <a href="${window.UP_LINKS.download}" target="_blank" rel="noopener" class="hidden rounded-lg bg-emerald-600 hover:bg-emerald-700 px-3.5 py-2 text-sm font-semibold text-white shadow-sm transition sm:inline-flex">Download app</a>
          <a href="${REPO}" target="_blank" rel="noopener" title="GitHub" class="rounded-lg p-2 text-slate-500 transition hover:bg-slate-100 hover:text-slate-900 dark:hover:bg-slate-800 dark:hover:text-white">${GITHUB_ICON}</a>
        </div>
      </header>
      <div id="up-backdrop" class="fixed inset-0 z-30 hidden bg-slate-900/40 backdrop-blur-sm lg:hidden"></div>
      <aside id="up-sidebar" class="fixed inset-y-0 left-0 z-40 w-[280px] -translate-x-full overflow-y-auto border-r border-slate-200 bg-white px-3 pb-8 pt-20 transition-transform lg:top-16 lg:translate-x-0 lg:pt-6 dark:border-slate-800 dark:bg-slate-950">
        ${nav(current)}
        <div class="mx-1 mt-4 rounded-2xl bg-slate-900 p-4 text-white ring-1 ring-slate-800 dark:bg-slate-900">
          <div class="text-sm font-semibold">Need the app or driver?</div>
          <p class="mt-1 text-xs text-slate-300">Download Universal Printer and the printer driver for Android, Windows or Linux, add a printer, then come back here.</p>
          <a href="${window.UP_LINKS.download}" target="_blank" rel="noopener" class="mt-3 inline-flex rounded-lg bg-emerald-500 px-3 py-1.5 text-xs font-semibold text-white shadow-sm hover:bg-emerald-400">Download app &amp; driver</a>
        </div>
        <a href="${REPO}" target="_blank" rel="noopener" class="mx-1 mt-3 flex items-center gap-3 rounded-2xl border border-slate-200 p-3 text-sm transition hover:border-slate-400 dark:border-slate-800 dark:hover:border-slate-600">
          <span class="text-slate-700 dark:text-slate-300">${GITHUB_ICON}</span>
          <span class="leading-tight"><span class="block font-semibold">Source on GitHub</span><span class="text-xs text-slate-500">mdsazzad0002/Universal-Printer-Driver</span></span>
        </a>
      </aside>
      <main class="lg:pl-[280px]">
        <div id="up-slot"></div>
        ${pager(current)}
      </main>`;
    document.getElementById('up-slot').replaceWith(content);

    // Mobile drawer.
    const sidebar = document.getElementById('up-sidebar');
    const backdrop = document.getElementById('up-backdrop');
    const toggle = open => {
      sidebar.classList.toggle('-translate-x-full', !open);
      backdrop.classList.toggle('hidden', !open);
    };
    document.getElementById('up-menu').onclick = () => toggle(sidebar.classList.contains('-translate-x-full'));
    backdrop.onclick = () => toggle(false);

    // Copy buttons on code blocks.
    document.querySelectorAll('pre[data-copy]').forEach(pre => {
      const wrap = document.createElement('div');
      wrap.className = 'group relative';
      pre.replaceWith(wrap);
      wrap.appendChild(pre);
      const btn = document.createElement('button');
      btn.textContent = 'Copy';
      btn.className = 'absolute right-3 top-3 rounded-md bg-white/10 px-2 py-1 text-xs font-medium text-slate-300 opacity-0 ring-1 ring-white/15 transition hover:bg-white/20 group-hover:opacity-100 cursor-pointer';
      btn.onclick = () => UI.copy(pre.innerText, btn);
      wrap.appendChild(btn);
    });

    checkConnection();
    setInterval(checkConnection, 8000);
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', build);
  else build();
})();
