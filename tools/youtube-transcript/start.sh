#!/usr/bin/env bash
set -euo pipefail
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
cd -- "$(dirname -- "$0")"
if ! command -v uv >/dev/null 2>&1; then
  printf '%s\n' '需要先安装 uv：https://docs.astral.sh/uv/getting-started/installation/'
  exit 1
fi
exec uv run --extra whisper python app.py --open "$@"
