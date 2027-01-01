# Server cache + compression proposal (speed checklist item 18): NOT applied

Owner 2026-12-16 speed checklist, item 18 («gzip/brotli + long browser cache for versioned static files»).
This is a **proposal only**. Nothing on the server has been changed. Applying it needs:
1. the owner's word;
2. the main chat to run the read-only checks below on the live server;
3. the change itself, made by whoever runs `dashboard.swnwclinics.com` (Contabo, nginx).

It builds on the earlier draft `docs/STATIC-CACHE-ASSETS-20261105.md`. That draft renamed files to full-hash names. Since then every local asset reference carries a **content-hash query** `?v=h-<12 hex>` (`scripts/stamp-versions.py`, run after every merge). That covers `index.html` and the `?v=` references inside JS and CSS, so no renaming or packaging step is needed: nginx can decide from the query string alone.

## Why
Measured with `scripts/perf/measure-screens.cjs` (home screen, 390px phone, Slow 4G, CPU ×4; see `docs/perf/2026-12-16-baseline.md`):

| Case | Open time |
|---|---|
| warm open with today's `max-age=600`, after 10 min idle (every file revalidated, ~590 requests) | **5.1 s** |
| warm open when `?v=` files are cached long-term (`MAXAGE=31536000`) | **2.1 s** |
| first ever open (cold) | ~18.5 s (unchanged by this; see items 1, 17) |

Staff open the dashboard many times a day with gaps longer than 10 minutes, so most real opens are the 5.1 s case. After a release only the files that really changed get a new `?v=` and are downloaded again.

## Read-only checks first (main chat, on the bridge; nothing is written)
```bash
H=https://dashboard.swnwclinics.com
for p in / /index.html /config.js "/assets/js/app.js?v=$(grep -o 'assets/js/app.js?v=[^"]*' index.html | head -1 | cut -d= -f2)" /assets/fonts/BigVesta-Regular.woff2 /assets/img/logo.svg; do
  echo "== $p"; curl -sSI -H 'Accept-Encoding: br, gzip' "$H$p" | grep -iE '^(HTTP|cache-control|content-encoding|etag|last-modified|vary|server)'
done
nginx -v 2>&1; nginx -V 2>&1 | tr ' ' '\n' | grep -i brotli   # is ngx_brotli available?
```
Record the output here before changing anything. That's the "before" for the rollback.

## Proposed nginx config (for the dashboard's `server { }` block)
```nginx
# 1) Cache policy from the content-hash stamp in the query string.
#    ?v=h-<12 hex> is computed from the file's CONTENT after every merge, so the same URL never gets different bytes.
map $arg_v $ssmpd_static_cache {
    "~^h-[0-9a-f]{12}$"  "public, max-age=31536000, immutable";
    default              "no-cache";            # no stamp / old ?v=1 → revalidate every time (ETag/304, same as today or stricter)
}

# 2) Compression (gzip is standard; brotli only if the ngx_brotli module is installed: see the check above)
gzip on;
gzip_vary on;
gzip_comp_level 6;
gzip_min_length 1024;
gzip_types text/css application/javascript text/javascript application/json image/svg+xml text/plain;
# brotli on; brotli_comp_level 5; brotli_types text/css application/javascript text/javascript application/json image/svg+xml text/plain;

# 3) The page itself and the live settings: always revalidate (a release must show up at once)
location = / { add_header Cache-Control "no-cache" always; <SECURITY HEADERS>; try_files /index.html =404; }
location = /index.html { add_header Cache-Control "no-cache" always; <SECURITY HEADERS>; try_files $uri =404; }
location = /config.js  { add_header Cache-Control "no-cache" always; <SECURITY HEADERS>; try_files $uri =404; }

# 4) JS / CSS: immutable only when the request carries the content-hash stamp
location ~* \.(?:js|css)$ {
    add_header Cache-Control $ssmpd_static_cache always;
    <SECURITY HEADERS>
    try_files $uri =404;
}

# 5) Fonts and images are referenced from CSS without a stamp: a short cache, then revalidation
location ~* \.(?:woff2|svg|png|jpg|jpeg|webp|ico)$ {
    add_header Cache-Control "public, max-age=86400" always;
    <SECURITY HEADERS>
    try_files $uri =404;
}
```
`<SECURITY HEADERS>` means: copy the server's existing `add_header` security lines into each `location`. In nginx, an `add_header` inside a `location` replaces the ones from the `server` level, so leaving them out would silently drop them. Keep the block's existing `X-Robots-Tag`, `X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy` and any CSP.

Notes:
- **Old pages still open during a release:** an open tab keeps its old `?v=` URLs. They stay cached (immutable) or still exist on the server, because the old files are replaced by new content under new `?v=` values, not removed. The worst case is the same as today: the tab is told to refresh (`update-notice`).
- **Files loaded without a stamp** (dynamic loaders that build a URL without `?v=`, the patient portal, legal pages) get `no-cache`. That's the same freshness as today or better.
- **CDN files** (supabase-js, SheetJS, jsPDF, html2canvas) come from their own CDNs with their own long cache, so nothing changes for them.
- **`config.js` stays revalidating**, because it holds the live connection settings. `index.html` too, so a release is seen on the next open.

## Verification after applying (main chat, read-only)
1. `nginx -t` passes, then a reload (not a restart).
2. Re-run the curl block above and check:
   - `index.html`, `/` and `config.js` → `Cache-Control: no-cache`;
   - `app.js?v=h-…` → `public, max-age=31536000, immutable` plus `Content-Encoding: br` or `gzip`;
   - `app.js` with no query → `no-cache`;
   - the font → `max-age=86400`;
   - all the security headers are still present on every response.
3. Open the dashboard in a normal browser and sign in:
   - DevTools → Network on the second open shows `(disk cache)` / `(memory cache)` for the `?v=` files and a 200/304 for `index.html`;
   - the login, home, reception, accounting, leads and ads screens open and work.
4. After the next release, the changed files load with their new `?v=` (the update notice still appears for open tabs).
5. Optional: re-measure with `MAXAGE=31536000 node scripts/perf/measure-screens.cjs` against a copy, and compare with the table above.

## Rollback
Restore the saved previous server block (keep a copy as `…conf.bak-2026-12-16` before editing), then `nginx -t` and reload. No data, database or file is touched. Browsers that already cached `?v=` files keep them, which is harmless because a changed file always gets a new `?v=`.

## Not included (needs the owner)
**Minifying JS/CSS at deploy:**
- It would cut roughly another 20–30% of the ~2.1 MB of gzipped JS.
- It changes the project's "no build step" rule, so it's the owner's decision.
- If chosen, it belongs in the deploy step on the server, never in the repository files.
