#!/bin/sh
# Sellbird container entrypoint. Reads the Anthropic API key from a Docker
# secret into the environment, then runs the CLI. The key is never written
# to disk and never passed on the command line.
set -eu
umask 077
mkdir -p "$HOME"
if [ -r /run/secrets/anthropic_api_key ]; then
  ANTHROPIC_API_KEY="$(cat /run/secrets/anthropic_api_key)"
  export ANTHROPIC_API_KEY
fi
exec python -m sellbird "$@"
