#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

PYTHON_BIN="${PYTHON_BIN:-python3}"

if command -v pipx >/dev/null 2>&1; then
  pipx install --force --editable .
else
  "$PYTHON_BIN" -m pip install --user -U .
fi

echo "Installed OpenViking from source."
