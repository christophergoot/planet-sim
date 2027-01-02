# Web build & GitHub Pages deployment

Planet Sim is exported to WebAssembly by Godot and published to GitHub Pages by
the workflow in `.github/workflows/deploy-web.yml`.

Live URL: **https://planet.christophergoot.com/**
(the default `https://christophergoot.github.io/planet-sim/` redirects there once
the custom domain is set up).

---

## One-time setup

### 1. Create the GitHub repository

1. Go to <https://github.com/new>.
2. Name it **`planet-sim`**.
3. Choose visibility:
   - **Public** – GitHub Pages is free.
   - **Private** – Pages needs a paid plan (Pro, Team or Enterprise). On the
     free plan, the deploy step will fail with a "Pages not enabled" error.
4. Leave **"Add a README"**, .gitignore and license **unchecked** (the repo must
   be empty).

### 2. Push the project

From the project folder:

```bash
git remote add origin https://github.com/<your-github-username>/planet-sim.git
git push -u origin main
```

### 3. Turn on GitHub Pages with Actions as the source

1. In the repo, open **Settings → Pages**.
2. Under **Build and deployment → Source**, choose **GitHub Actions**.
   (Not "Deploy from a branch". The workflow uploads the build itself.)

That's it. No secrets or tokens are needed: the workflow uses GitHub's
built-in OIDC token (`id-token: write`) to deploy.

### 4. Run the first deployment

The push in step 2 already started the workflow, but it may have failed if
Pages wasn't enabled yet. Re-run it:

**Actions → Build & Deploy Web → Run workflow** (branch `main`).

When it turns green, the URL appears on the **deploy** job and under
**Settings → Pages**. The first build takes about 2–3 minutes. Later builds
take about 1 minute because Godot is cached.

---

## Custom domain: planet.christophergoot.com (Cloudflare DNS)

Do these steps after the first successful deploy to `github.io`.

### 1. (Recommended) Verify the domain with GitHub

This stops anyone else's GitHub Pages site from claiming a subdomain of
`christophergoot.com`.

1. GitHub → your **profile picture → Settings → Pages** (account settings, not
   repo settings) → **Add a domain** → enter `christophergoot.com`.
2. GitHub shows a TXT record, something like
   `_github-pages-challenge-christophergoot` with a random value.
3. In **Cloudflare → christophergoot.com → DNS → Records → Add record**:
   - Type **TXT**, Name `_github-pages-challenge-christophergoot`,
     Content: the value GitHub showed.
4. Back in GitHub, click **Verify**. DNS can take a few minutes.

### 2. Add the DNS record in Cloudflare

**Cloudflare → christophergoot.com → DNS → Records → Add record**:

| Type | Name | Target | Proxy status | TTL |
|---|---|---|---|---|
| `CNAME` | `planet` | `christophergoot.github.io` | **DNS only** (grey cloud) | Auto |

- The target is your GitHub user domain only: no `/planet-sim`, no `https://`.
- Keep the proxy **off** (grey cloud). GitHub needs to see its own IPs to issue
  the HTTPS certificate, and the orange-cloud proxy hides them.

### 3. Set the custom domain on the repo

1. **Repo → Settings → Pages → Custom domain** → enter
   `planet.christophergoot.com` → **Save**.
2. Wait for the DNS check to pass (green "DNS check successful"). This usually
   takes a few minutes, up to an hour.
3. Wait for the certificate. When **Enforce HTTPS** becomes clickable
   (usually 15–60 minutes), tick it.

This site deploys from GitHub Actions, so the domain lives in the repo
settings, not in a `CNAME` file. GitHub ignores `CNAME` files for Actions
deployments, so there's nothing to commit.

### 4. Check it

```bash
dig +short planet.christophergoot.com CNAME   # -> christophergoot.github.io.
curl -sI https://planet.christophergoot.com | head -1   # -> HTTP/2 200
```

### Optional: turning the Cloudflare proxy on later

Once **Enforce HTTPS** is ticked and working, you *may* switch the record to
**Proxied** (orange cloud) for Cloudflare caching. If you do, set
**SSL/TLS → Overview → Encryption mode** to **Full (strict)**. "Flexible" causes
an endless redirect loop with GitHub's HTTPS enforcement. If you leave the
proxy on, GitHub can't renew its certificate, so DNS-only is the simplest
setup.

A proxied record also lets Cloudflare add the `Cross-Origin-Opener-Policy` and
`Cross-Origin-Embedder-Policy` headers (via **Rules → Transform Rules → Modify
Response Header**), which multi-threaded Godot web builds need. This MVP is
single-threaded, so it isn't needed now.

---

## How the pipeline works

| Event | What happens |
|---|---|
| Push to `main` | Export → deploy to Pages |
| Pull request | Export only (checks the build still works; nothing is published) |
| Manual "Run workflow" | Export → deploy |

Steps in the **build** job:

1. **Download Godot 4.3** (headless Linux editor) and the official export
   templates from the Godot GitHub releases. Only the `web_*` templates are kept,
   and they're cached between runs.
2. **Install templates** into `~/.local/share/godot/export_templates/4.3.stable/`.
3. **Import** the project (`godot --headless --import`) to build the `.godot/` cache.
4. **Export** with the `Web` preset from `export_presets.cfg` into `build/web/`,
   then check that `index.html`, `index.wasm` and `index.pck` exist.
5. **Upload** `build/web/` as the Pages artifact.

The **deploy** job publishes that artifact with `actions/deploy-pages`.

### Why these export settings

- **Compatibility renderer** (`project.godot`): Godot 4's web export only
  supports the Compatibility (WebGL 2) renderer. Forward+ and Mobile don't run
  in browsers. The desktop build uses it too, so both look the same.
- **Thread support off** (`variant/thread_support=false`): multi-threaded web
  builds need the `Cross-Origin-Opener-Policy` and `Cross-Origin-Embedder-Policy`
  HTTP headers, and GitHub Pages can't send custom headers. Single-threaded
  builds (Godot 4.3+) work without them. If you ever add threads, you'd need a
  host that sets those headers (Netlify, Cloudflare Pages, itch.io) or a
  service-worker workaround.
- **Canvas resize policy = adaptive**: the game fills the browser window.

### What the browser version does differently

WebAssembly runs scripts slower and on one thread, and laptops' graphics are weaker, so on
the web:

- the planet is drawn with a quarter of the triangles (`SPLIT_WEB` in `scripts/surface_mesh.gd`),
  one shadow map instead of four, 2x antialiasing and no depth prepass (`.web` lines in `project.godot`);
- the 3D view has a pixel limit, and its resolution (then its shadows) steps down if frames stay
  slow (`scripts/web_quality.gd`); panels and text stay sharp;
- evolution gets a smaller share of each frame (`LIFE_*_WEB` in `scripts/main.gd`) and takes
  longer ticks instead. Plate moves and climate updates are spread over frames (`scripts/pacer.gd`).

### Finding a graphics fault

If a browser draws the page wrongly (smeared colours, blocks, missing parts), add `?off=` and
part names to the address to leave those parts of the 3D view out from the first frame on, e.g.
`https://planet.christophergoot.com/?off=shadows,clouds`. The parts are `aa` (antialiasing),
`scale` (the reduced 3D resolution), `shadows`, `clouds`, `air`, `sea`, `land`, `sky` and `all`
(`scripts/web_test.gd`). When leaving one out cures it, that part sets the fault off.

### Upgrading Godot

Change `GODOT_VERSION` in the workflow, then open the project in that editor
version locally and commit any changes it makes to `project.godot` or
`export_presets.cfg`. The cache key includes the version, so the new version is
downloaded automatically.

---

## Building and testing the web version locally

1. In the Godot editor, go to **Editor → Manage Export Templates → Download and
   Install** (once per Godot version).
2. **Project → Export… → Web → Export Project** and save as
   `build/web/index.html`. (`build/` is git-ignored.)
3. Serve it over HTTP. Opening the file directly with `file://` won't work:

   ```bash
   python3 -m http.server 8000 --directory build/web
   ```

   Then open <http://localhost:8000>.

Alternatively, with a Web export preset present, the editor's **Remote Debug /
"Run in Browser"** button (top right) builds and opens it for you.

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| Deploy job: `Failed to create deployment (status: 404)` / "Pages not enabled" | Do setup step 3 (Source = GitHub Actions). On a private repo you need a paid plan, or make the repo public. |
| Deploy job: "Branch is not allowed to deploy to github-pages" | Only `main` can deploy by default. Run the workflow from `main`, or add the branch under **Settings → Environments → github-pages**. |
| Export step: "No export template found" | `GODOT_VERSION` doesn't match a real release, or the template download failed. Check the "Download Godot" step log. |
| Export step: preset "Web" not found | `export_presets.cfg` must be committed (it is not git-ignored in this repo). |
| Page shows "The following features required to run Godot projects on the Web are missing: Cross Origin Isolation / SharedArrayBuffer" | Thread support got switched back on in the export preset. Turn **Thread Support** off in the Web preset and commit `export_presets.cfg`. |
| Very slow, even the setup screen | The browser may be drawing without the graphics chip. In Chrome or Edge open `chrome://gpu`; if WebGL says "Software only", turn on **Settings → System → Use graphics acceleration when available** and restart the browser. |
| Page shows "Secure Context - Check web server configuration (use HTTPS)" | The page was opened over `http://`, where Godot refuses to run. Tick **Settings → Pages → Enforce HTTPS**. The page also switches itself to `https://` on the live domain (`html/head_include` in `export_presets.cfg`; update the host name there if the domain changes). |
| Page shows WebGL 2 errors | The browser or GPU has no WebGL 2. Try a current Chrome, Firefox or Edge, or Safari 15+. |
| Custom domain: "DNS check unsuccessful" / "improperly configured" | The `planet` CNAME must point to `christophergoot.github.io` with the Cloudflare proxy **off**. Wait for DNS to propagate, then click **Check again** or remove and re-add the domain. |
| Custom domain: "Enforce HTTPS" stays greyed out | Certificate not issued yet. Keep the record DNS-only and wait up to 24 h. Removing and re-adding the custom domain restarts issuance. |
| `ERR_TOO_MANY_REDIRECTS` on the custom domain | Cloudflare proxy is on with SSL mode "Flexible". Switch the record to DNS only, or set SSL mode to **Full (strict)**. |
| Old version still showing after a deploy | Hard-refresh (Ctrl/Cmd+Shift+R). Pages caches for up to ~10 minutes. |
