# tlbx on Railway

A browser-reachable workstation: [tlbx](https://github.com/tlbx-ai/tlbx) — persistent shells and
coding-agent sessions in a browser — behind a Caddy gateway, with a volume that keeps your home
directory, repositories and tool installs across redeploys.

[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/deploy/tlbx)

## Services

| Service | Image | Public | Role |
|---|---|---|---|
| `caddy` | `caddy:2.11.9-alpine` | **yes** | The only way in. Terminates Railway's plain HTTP and proxies to tlbx over HTTPS. |
| `tlbx` | `node:22-bookworm-slim` + pinned `mt` binary | no | The server, your shells, and the volume at `/data`. |

This pins tlbx **v11.6.0**. Upstream publishes no container image, so `tlbx/Dockerfile` installs the release archive and
verifies it against a pinned sha256. The base is a Node image on purpose: the coding agents people
run inside tlbx (Claude Code, Codex, Gemini CLI, OpenCode) are npm packages.

## Variables

| Service | Variable | Default | Purpose |
|---|---|---|---|
| `tlbx` | `TLBX_PASSWORD` | generated (48 chars) | Login password. Read it from this service's variables after deploying. Upstream accepts 10–1024 characters; the container refuses a missing or short password. |
| `tlbx` | `PORT` | `8080` | Baked into the image. |
| `tlbx` | `TLBX_BIND` | `::` | Baked. Dual-stack, for Railway's IPv6 private network. |
| `tlbx` | `TLBX_SETTINGS_DIR` | `/data/tlbx` | Baked. All state — settings, secrets, certificate — lives here. |
| `tlbx` | `HOME` | `/data/home` | Baked. Your shell home, on the volume. |
| `tlbx` | `NPM_CONFIG_PREFIX` | `/data/npm-global` | Baked. `npm i -g` survives redeploys. |
| `tlbx` | `MISE_DATA_DIR` | `/data/mise` | Baked. Toolchains installed with mise survive redeploys. |

The template asks for nothing: `TLBX_PASSWORD` is generated with `${{secret(48)}}`, which is both
zero-input and stronger than anything a deploy form would coax out of someone. Read it from the
`tlbx` service's variables to sign in.

`TLBX_PASSWORD` is reapplied on every boot, so it is the single source of truth. A password changed
in the web UI is reset by the next redeploy — change it in Railway instead.

## What persists

The volume is mounted at `/data` and holds the things that make this a workstation rather than a
scratch container:

- `/data/home` — your shell home: repositories, dotfiles, SSH keys, agent configuration.
- `/data/npm-global` — globally installed npm packages, so `npm i -g @anthropic-ai/claude-code`
  survives a redeploy.
- `/data/mise` — toolchains installed with [mise](https://mise.jdx.dev). The image ships Node only;
  `mise use -g python@3.13` (or go, rust, a different node) gets you the rest without rebuilding it,
  and the shims directory is already on `PATH`.
- `/data/tlbx` — tlbx's own settings, secrets and self-signed certificate.

**Sessions do not persist.** Files survive a redeploy; running shells and agent sessions do not.
tlbx keeps sessions alive while its host stays awake, and a Railway redeploy replaces the host.

## Why it is shaped this way

Four things drive the configuration, and three of them produce a deployment that looks fine and is
not:

- **tlbx serves HTTPS only.** `app.Urls.Add($"https://{bind}:{port}")` is hardcoded; there is no
  HTTP mode. Railway's edge speaks plain HTTP to a container, so Caddy sits in front, answers the
  platform health check itself on `/up`, and dials tlbx over HTTPS with verification skipped — the
  certificate is self-signed and the hop never leaves Railway's private network.
- **The browser's `Origin` must match the `Host` tlbx receives.** `RequestOriginPolicy.cs` compares
  scheme, host **and** port against `request.Host`, and Caddy's TLS transport rewrites `Host` to the
  upstream address. Left alone, every WebSocket the UI opens returns 403 and the editor loads but
  never connects. `header_up Host {http.request.hostport}` restores the client's host verbatim.
  Use `{http.request.hostport}`, not `{host}` — the latter drops the port.
- **`X-Forwarded-Proto: https` is required.** TLS ends at Railway's edge, so without it tlbx hands
  the browser `ws://` URLs that an `https` page refuses as mixed content.
- **The volume arrives root-owned with a `lost+found`.** Everything lives in subdirectories, created
  by the entrypoint, never at the mount root.

## What does not work here

**Docker inside the box.** Railway containers are not privileged, so agents that want to build or
run containers cannot.

App previews (since v11.1.8) share the main listener and derive their origin from the request's scheme
and Host. They no longer require a second public port; Caddy forwards the preview routes along
with the rest of the app. Local Connect is optional: ordinary password login through Caddy needs
no peer pairing.

## Security

This service is a shell on a public URL. Treat it accordingly.

tlbx itself is fail-closed and unusually strict, which is the main reason this was worth building:
HTTPS and a password are mandatory and cannot be disabled, passwords are 10–1024 characters hashed
with PBKDF2-HMAC-SHA256 at 600,000 iterations, failed attempts trigger accumulating lockouts, and
browser mutations and WebSocket handshakes are same-origin checked. The entrypoint refuses to start
without `TLBX_PASSWORD`, and refuses a password under 10 characters.

Upstream scopes remote access to a trusted LAN or a private VPN. A Railway domain is neither. Use a
long generated password, and prefer Railway's private networking or a VPN if you can.

## First run

1. Copy `TLBX_PASSWORD` from the `tlbx` service's variables — it was generated for you.
2. Open the `caddy` service's URL and sign in.
3. The browser will trust Railway's certificate, not tlbx's. The fingerprint-verification workflow
   in upstream's documentation (`mt --fingerprint`) applies to a direct connection, not to this one:
   here the gateway is the trust boundary.
4. To install an agent: open a terminal and `npm i -g` it. It lands in `/data/npm-global` and
   survives redeploys.

## Upgrading tlbx

Bump `TLBX_VERSION` in `tlbx/Dockerfile` **and** the matching `TLBX_SHA256_*` digests, then push.

Upstream releases several times a day and marks most of them prerelease; pin a stable tag. At the
time of writing this template pins `v11.6.0`, the second stable tag after `v11.1.8`.

The archive bundles `mt`, `mthost` and `mtagenthost`, built with .NET 11 Native AOT. No separate
.NET runtime is installed. The Linux executables link libc and libm; native SQLite and Skia
libraries are embedded and extracted by tlbx. `TLBX_SETTINGS_DIR`, the startup CLI flags,
PBKDF2 password storage and persisted certificate handling remain supported in this tag.
The v11.6.0 archive reports `mt` 11.6.0 and helper versions `mthost` / `mtagenthost` 11.5.22.

### Upgrade notes (2026-12-27: mise 2026.12.18, tlbx stays on v11.6.0)

Only mise moves. Redeploying keeps everything on `/data`, and tools installed with the older mise
keep working. What changes concerns tools you added yourself: the registry no longer falls back to
third-party asdf plugins (2026.12.3; installed plugins stay, an explicit `asdf:owner/repo` key still
works, and a shorthand whose other backends you disabled now fails), `mise lock` fails instead of
warning when a pypi tool's uv is configured but not installed (2026.12.6), and an empty `CI`, `CI=0`
and `CI=false` no longer count as CI (2026.12.17).

One thing a redeploy does not keep, on this pin and on the earlier ones: the certificate's private
key. tlbx encrypts `/data/tlbx/tlbx.key.enc` with a key derived from `/etc/machine-id`, or from the
hostname when that file is missing, as it is in this image. Every Railway deployment gets a new
hostname, so after a redeploy tlbx logs `Certificate load failed` and serves an "emergency fallback
certificate". Nothing changes for the browser, because the gateway does not verify that hop, but the
fingerprint the entrypoint prints at boot is then not the certificate in use. Measured on 2026-12-27
with the previous image and with this one.

tlbx v12 (stable since v12.4.5) is not a pin bump for this template. Its release archive is laid out
differently: the server is `tlbx-server`, started by a `tlbx` supervisor, and the `mt` it still ships
is a v11-to-v12 migration helper that on Linux hands over to `systemd-run` and `tlbx setup`, which a
container does not have. `tlbx/Dockerfile` and `tlbx/entrypoint.sh` call `mt` for the version check,
the certificate, the password and the server itself, so moving to v12 means porting both and
rehearsing the settings migration on an existing volume.

### Upgrade notes (2026-12-02: tlbx v11.6.0, mise 2026.12.1)

Redeploying keeps everything on `/data`: password, certificate fingerprint, home directory and
mise installs. Running sessions end, as on every redeploy. tlbx v11.5.0 and v11.6.0 change the
interface and agent features; the same-origin check, login API and startup flags this template
uses are unchanged. mise 2026.11.15 removed the `ubi:` backend, and 2026.12.0 removed the
`env.mise.*` directive spelling, `value`/`values` in `_.file`/`_.path`/`_.source` tables and
the `shorthands_file` setting. If your global config in `/data/mise/config` uses any of those,
switch to the replacements in the
[2026.11.15](https://github.com/jdx/mise/releases/tag/v2026.11.15) and
[2026.12.0](https://github.com/jdx/mise/releases/tag/v2026.12.0) release notes.

## Files

```
tlbx/Dockerfile      pinned release binary + mise, both verified by sha256, on a Node base
tlbx/entrypoint.sh   refuses a missing or short password, seeds cert and password, execs mt
caddy/Caddyfile      health endpoint, HTTPS upstream, Host and X-Forwarded-Proto handling
caddy/Dockerfile     caddy:2.11.9-alpine
```

## Licences

tlbx is [AGPL-3.0](https://github.com/tlbx-ai/tlbx/blob/main/LICENSE) and offers commercial
licensing. Caddy is Apache-2.0. The glue in this repository is MIT.
