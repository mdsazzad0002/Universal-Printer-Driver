# Developer examples

Ready-to-run web pages that print through Universal Printer, inside a small
docs site with one shared menu and the app logo.

**Download the app and printer driver:** https://portal.likesoftbd.com/downloads

**Run online:** https://mdsazzad0002.github.io/Universal-Printer-Driver/
(GitHub Pages, served from the `docs/` folder of `main`).

**Run locally:**

```bash
git clone https://github.com/mdsazzad0002/Universal-Printer-Driver.git
cd Universal-Printer-Driver/docs
python3 -m http.server 8080      # optional; double-clicking index.html works too
# open http://localhost:8080
```

| File | Stack | Shows |
|---|---|---|
| [`../index.html`](../index.html) | Tailwind | Docs home: how to run, examples, client, endpoints |
| [`01-quick-print.html`](01-quick-print.html) | Plain `fetch` | The smallest print call: no library, no token |
| [`universal-print.js`](universal-print.js) | Plain JS (no dependencies) | Reusable client: pairing, token in **localStorage**, routes, print, batch, drawer, job status |
| [`02-setup-tailwind.html`](02-setup-tailwind.html) | Tailwind + `universal-print.js` | Printer settings page: app address, pairing, receipt details saved in localStorage, choose a printer per print type, test print |
| [`03-pos-checkout-tailwind.html`](03-pos-checkout-tailwind.html) | Tailwind + `universal-print.js` | POS checkout: cart kept in localStorage, invoice + kitchen ticket in one batch, cash opens the drawer, "No sale" button |
| [`04-labels-tailwind.html`](04-labels-tailwind.html) | Tailwind + `universal-print.js` | Barcode / price labels with a live preview; label size and recent labels in localStorage |
| [`05-vue-console.html`](05-vue-console.html) | Vue 3 (CDN) + Tailwind + `universal-print.js` | A small Vue app with no build step: live status, receipt / text / label composer, job history in localStorage |

Start with **02** (setup), then open **03** or **04**: they read what 02 saved.

`../layout.js` adds the shared header (logo, live connection status, GitHub and
download links), the sidebar menu and previous / next links to every page.
It only styles the docs; your own pages need just `universal-print.js`.

## Quick start

1. Open Universal Printer and add a printer.
2. Open `02-setup-tailwind.html` in a browser on the same device and press **Test**.
   - If the status says **Pairing needed** (another device, or *Require API
     token* is on), press **Pair** and tap **Allow** in the app.
3. Choose a printer for each print type and press **Save printers**.
4. Open `03-pos-checkout-tailwind.html`, add items and press **Checkout & print**.

From another device on the same Wi-Fi, turn on **Connect → Allow other devices
on Wi-Fi** in the app and enter `http://<phone-ip>:8765` as the app address.

## What is saved in localStorage

`universal-print.js` keeps everything under one key, `universal_print`
(change it with the `storageKey` option):

```json
{
  "baseUrl": "http://127.0.0.1:8765",
  "token": "a1b2…",
  "store": { "storeName": "My Shop", "storePhone": "…", "storeAddress": "…", "footer": "…", "kitchenTicket": true },
  "labelSize": { "width": 50, "height": 30 },
  "recentLabels": [ { "name": "…", "barcode": "…", "price": "…" } ]
}
```

Add your own values with `up.save({ ... })` and read them with `up.settings`.
A `401` (token revoked in the app) removes the token automatically, so the
next setup pairs again. The POS example keeps its cart under `pos_cart`.

## `universal-print.js` in your own page

```html
<script src="universal-print.js"></script>
<script>
  const up = new UniversalPrint({ clientId: 'my-pos', clientName: 'My POS – Counter 1' });

  // Pairs only if the app needs a token and none is saved yet.
  await up.connect(code => alert(`Confirm code ${code} in Universal Printer`));

  await up.syncRoutes([
    { key: 'invoice', name: 'Customer invoice' },
    { key: 'kitchen', name: 'Kitchen order' },
  ]);

  const job = await up.print({
    route: 'invoice',
    reference: 'INV-1001',          // same reference = never printed twice
    payment_method: 'cash',
    content: { store_name: 'My Shop', items: [{ name: 'Tea', qty: 2, price: 20 }], total: 40 },
  });
  const done = await up.waitForJob(job.job_id);   // completed | failed | cancelled
</script>
```

| Method | Calls |
|---|---|
| `ping()`, `isReady()` | `GET /api/ping` |
| `pair(onCode)`, `connect(onCode)` | `POST /api/pair`, `GET /api/pair/{id}` |
| `config()`, `printers()`, `routes()` | `GET /api/config`, `/api/printers`, `/api/routes` |
| `syncRoutes(routes, prune)` | `PUT /api/routes` |
| `print(job)`, `printBatch(jobs)` | `POST /api/print`, `/api/print/batch` |
| `openDrawer({ route })` | `POST /api/drawer` |
| `job(id)`, `waitForJob(id)` | `GET /api/jobs/{id}` |
| `save(values)`, `settings`, `reset()` | localStorage |

Errors are thrown as `UniversalPrint.Error` with `status` (`0` = app not
reachable) and `body`.

## Tailwind: CDN or build

The examples load Tailwind v4 from a CDN, which is the quickest way to try them:

```html
<script src="https://cdn.jsdelivr.net/npm/@tailwindcss/browser@4"></script>
```

For production, build a CSS file instead so the page works offline and loads
faster:

```bash
npm install tailwindcss @tailwindcss/cli
echo '@import "tailwindcss";' > input.css
npx @tailwindcss/cli -i input.css -o tailwind.css --minify
```

Tailwind scans the HTML files in the folder for class names. Then replace the
CDN `<script>` with:

```html
<link rel="stylesheet" href="tailwind.css">
```

Dark mode follows the system setting (`dark:` classes) in both cases.

Without Tailwind, `universal-print.js` works the same: see
`01-quick-print.html` for plain HTML, or use it with React, Vue or any other
framework.

## Notes

- **HTTPS pages:** Chrome allows `fetch()` from an HTTPS page to
  `http://127.0.0.1`. Calls to another device's IP from an HTTPS page are
  blocked as mixed content, so serve your POS over HTTP on the local network
  or call the app from your server instead.
- Full API reference: [`../API.md`](../API.md).
