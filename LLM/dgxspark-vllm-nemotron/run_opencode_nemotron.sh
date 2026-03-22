#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

if [[ -f "$ROOT_DIR/env.sh" ]]; then
  # shellcheck disable=SC1091
  source "$ROOT_DIR/env.sh"
fi

export PATH="$HOME/.opencode/bin:$PATH"
export OPENCODE_CONFIG="$ROOT_DIR/opencode.json"

if ! command -v opencode >/dev/null 2>&1; then
  echo "opencode not found. Install with: curl -fsSL https://opencode.ai/install | bash" >&2
  exit 1
fi

if [[ $# -eq 0 ]]; then
  exec opencode .
else
  exec opencode "$@"
fi
