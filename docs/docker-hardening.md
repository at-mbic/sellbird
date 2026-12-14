# Hardened Docker setup (branch `hardening/option-a`)

This is the container setup Sellbird runs in on the laptop under Docker Desktop. It replaces the upstream
`network_mode: host`, whole-checkout mount and mounted Claude login folder.

## What changed, and why

| Area | Upstream | Here | Reason |
|---|---|---|---|
| Network | `network_mode: host` | Bridge network; port published to `127.0.0.1:3780` only | Host networking exposes every container port on the host. The published port is reachable from this laptop only. |
| Code | `.` bind-mounted read-write over `/app` | Code baked into the image, root-owned, read-only | The running app cannot change its own code. |
| Root filesystem | writable | `read_only: true`; `/tmp` is tmpfs (in memory) | Limits what a compromised process can persist. |
| Writable paths | everything | `data/` and `skills/` (bind mounts), `/tmp` (tmpfs) | Only data the app must keep is on disk. |
| `.env` | bind-mounted read-write | read-only bind mount | The browser cannot rewrite secrets. Edit it on the host. |
| Claude auth | `~/.claude` mounted read-write | Anthropic API key from a Docker secret; no login folder | No OAuth token sits on disk, and the key is read from a secret file. |
| Capabilities | default set | `cap_drop: [ALL]`, `no-new-privileges` | No privilege escalation; no Linux capabilities. |
| Resources | none | 2 GB memory, 512 processes | Limits a runaway process. |
| Base image | `python:3.12-slim` (tag) | `@sha256` digest pinned | Same bytes on every build. |
| Python deps | `requirements.txt` ranges | `requirements.lock` with `--require-hashes` | Every installed file is checked against a hash. |
| Claude CLI | `curl … install.sh \| bash` | npm `@anthropic-ai/claude-code@2.1.346` via a lockfile with integrity hashes; self-updater disabled | No script runs from the internet at build time; the version is fixed. |
| `libatomic1` | missing (Playwright fails) | installed explicitly | Upstream bug on this base image. |

## The dashboard bind

The dashboard refuses non-loopback addresses by design. In the container, `SELLBIRD_CONTAINER_BIND=1` lets it
listen on `0.0.0.0` inside the container's network. Docker then publishes the port to `127.0.0.1` on the host.
Outside the container, the loopback-only rule is unchanged. The Host-header check (`localhost` / `127.0.0.1`)
still applies, and so does the bearer token.

## Secrets

- `secrets/anthropic_api_key.txt` (git-ignored) holds the Anthropic API key. The operator writes it.
  The entrypoint reads it at start-up only.
- The entrypoint reads the file into `ANTHROPIC_API_KEY` in memory. It is not written to disk or the command line.
- Other keys stay in `.env` (laptop), as before. When the app moves to the NAS they move to OpenBao per the
  MASTER standard §16.

## Operating it

```powershell
docker compose up -d --build     # build, then start
docker compose ps                # status and health
docker compose logs --tail 50    # recent logs
```

The dashboard link is printed by `sellbird dashboard --url` inside the container:

```powershell
docker compose exec sellbird python -m sellbird dashboard --url
```

Do not paste the token into chat.

## Known limits (decisions pending)

1. **Writes outside `data/` and `skills/` fail.** The read-only root means the setup wizard cannot save
   `sellbird.local.yaml`, and the dashboard cannot save `.env` from the browser. Training writes
   `sellbird.local.yaml` too. Options: accept editing `.env` and `sellbird.yaml` on the host, or approve a small
   code change that moves those writes into `data/`.
2. **Chromium sandbox.** Playwright runs Chromium inside the container with `cap_drop: ALL`. Web crawling that
   needs JavaScript rendering must be tested before it is relied on.
3. **Actions pinned by tag.** The CI workflow pins GitHub Actions by version tag, not commit SHA. Pin to SHAs
   before the fork is used for production.
4. **Backups.** Under `SQLITE-SOP.md` a SQLite app needs a daily online-backup job. It is not built yet.
5. **Public fork.** GitHub does not allow a fork of a public repository to be private. `at-mbic/sellbird` is public
   and contains only upstream code.
