# Sellbird, hardened build (branch hardening/option-a).
# Every base image is pinned by digest. Refresh deliberately: change the digest
# in one PR, rebuild, and let CI scan the result.

# Stage 1: the Node runtime and the Claude Code CLI, pinned by lockfile with
# integrity hashes (docker/claude/package-lock.json). Scripts are not run.
FROM node:22-bookworm-slim@sha256:bb1bfa8eeb0ecbb463fc52f1b689d147b73f53cc57ab6cf0d22eb27504e27070 AS claude
WORKDIR /opt/claude
COPY docker/claude/package.json docker/claude/package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts --no-audit --no-fund

# Stage 2: the runtime image.
FROM python:3.12-slim@sha256:5b5fe805d367f8f5a359ded6ab2652b7f9a206453ee6ee789c0045ba6ec15016

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PLAYWRIGHT_BROWSERS_PATH=/ms-playwright \
    SELLBIRD_HOME=/app \
    SELLBIRD_CONTAINER_BIND=1

# libatomic1: the Playwright node driver needs it on this base image.
# curl is no longer installed: nothing is fetched from the network at build
# time except the pinned packages below.
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates libatomic1 \
    && rm -rf /var/lib/apt/lists/*

# Node runtime for the Claude CLI, copied from the pinned stage above.
COPY --from=claude /usr/local/bin/node /usr/local/bin/node
COPY --from=claude /opt/claude /opt/claude
# The npm package is a wrapper; its native binary ships in the pinned
# linux-x64 package. --ignore-scripts skips the wrapper's downloader on purpose.
RUN ln -s /opt/claude/node_modules/@anthropic-ai/claude-code-linux-x64/claude /usr/local/bin/claude \
    && claude --version | grep -q "^2.1.346" \
    && echo "Claude CLI pinned: 2.1.346"

WORKDIR /app

# Python dependencies from the hashed lockfile (pip checks every hash).
COPY requirements.lock .
RUN pip install --no-cache-dir --require-hashes -r requirements.lock \
    && playwright install --with-deps chromium \
    && rm -rf /var/lib/apt/lists/* /root/.cache

# Non-root runtime user. Code is owned by root and read-only to the app user.
ARG SELLBIRD_UID=1000
ARG SELLBIRD_GID=1000
RUN test "$SELLBIRD_UID" -gt 0 && test "$SELLBIRD_GID" -gt 0 \
    && groupadd --gid "$SELLBIRD_GID" sellbird \
    && useradd --create-home --uid "$SELLBIRD_UID" --gid "$SELLBIRD_GID" sellbird \
    && mkdir -p /app/data \
    && chown sellbird:sellbird /app/data \
    && chown -R sellbird:sellbird /ms-playwright

# Code is baked into the image. Compose mounts only data/ and skills/ writable.
COPY sellbird/ sellbird/
COPY prompts/ prompts/
COPY skills/ skills/
COPY sellbird.yaml .
COPY docker/entrypoint.sh /usr/local/bin/sellbird-entrypoint
RUN chmod 0755 /usr/local/bin/sellbird-entrypoint \
    && python -m venv /app/.venv

# Claude Code's CLI state and temp files go to a writable tmpfs, never to the
# image or to a mounted login folder. Auth comes from ANTHROPIC_API_KEY.
ENV HOME=/tmp/sellbird-home \
    CLAUDE_CONFIG_DIR=/tmp/sellbird-home/.claude \
    DISABLE_AUTOUPDATER=1 \
    PATH="/usr/local/bin:${PATH}"

USER sellbird

# The dashboard listens on the container's network; compose publishes it to
# 127.0.0.1 on the host only. Healthy = the dashboard accepts connections.
HEALTHCHECK --interval=1m --timeout=10s --start-period=1m --retries=3 \
  CMD python -c "import socket; socket.create_connection(('127.0.0.1', 3780), timeout=5).close()"

# Runs the CLI with the API key read from a Docker secret. Commands replace CMD.
ENTRYPOINT ["/usr/local/bin/sellbird-entrypoint"]
CMD ["python", "-m", "sellbird", "dashboard", "--host", "0.0.0.0", "--port", "3780"]
