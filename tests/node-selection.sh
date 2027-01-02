#!/usr/bin/env bash
# Run with bash. Use a real Node and npm's bundled SemVer, but no network,
# production installer entry point, downloads, or runtime/service changes.
set -euo pipefail

project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_node="$(command -v node)"
npm_cli_fixture="${NODE_SELECTION_NPM_CLI:-$("$test_node" -p \
  'require("node:path").resolve(process.execPath, "../../lib/node_modules/npm/bin/npm-cli.js")')}"
semver_dir="$(cd "$(dirname "$npm_cli_fixture")/../node_modules/semver" && pwd)" || {
  printf 'Set NODE_SELECTION_NPM_CLI to an npm CLI with a bundled SemVer dependency.\n' >&2
  exit 1
}

tmp_parent="$(cd "${TMPDIR:-/tmp}" && pwd -P)"
tmp="$(mktemp -d "$tmp_parent/dsh-node-selection.XXXXXXXX")"
cleanup() {
  case "$tmp" in "$tmp_parent"/dsh-node-selection.????????) rm -rf -- "$tmp" ;; esac
}
trap cleanup EXIT

# Load only the two production function definitions, not the action dispatcher.
source <(awk '
  /^ensure_node_for\(\) \{/ || /^select_compatible_node\(\) \{/ { selected=1 }
  /^install_node\(\) \{/ || /^npm_install_dsh\(\) \{/ { selected=0 }
  selected
' "$project_dir/install-core.sh")

node_bin() { printf '%s' "$test_node"; }
npm_cli() { printf '%s' "$tmp/npm/bin/npm-cli.js"; }
node_version() { printf '%s' "$current_node"; }
install_node() {
  printf '%s\n' "$1" >> "$ROOT/installs"
  current_node="${override_installed:-$1}"
}
step() { :; }
die() { printf '%s\n' "$*" >&2; exit 1; }

mkdir -p "$tmp/npm/bin" "$tmp/npm/node_modules"
ln -s "$semver_dir" "$tmp/npm/node_modules/semver"
cat > "$(npm_cli)" <<'JS'
const fs = require('node:fs');
const expected = ['view', '@deepseek-ai/dsh@1.2.3', 'engines.node', '--json'];
if (JSON.stringify(process.argv.slice(2)) !== JSON.stringify(expected)) process.exit(2);
fs.appendFileSync(`${process.env.TMPDIR}/requests`, 'view\n');
if (process.env.MOCK_REGISTRY === 'offline') process.exit(1);
process.stdout.write(process.env.MOCK_REGISTRY);
JS

test_case() (
  local name="$1" expected_status="$2" expected_installs="$3"
  local current_node="$4" NODE_VERSION="$5" ROOT="$tmp/$1" actual_status=0
  local override_installed="${8:-}"
  export MOCK_REGISTRY="$6"
  mkdir -p "$ROOT/tmp" "$ROOT/work/node_modules/@deepseek-ai/dsh"
  if [[ -n "${7:-}" ]]; then
    printf '%s\n' "$7" > "$ROOT/work/node_modules/@deepseek-ai/dsh/package.json"
  fi
  : > "$ROOT/installs"
  : > "$ROOT/tmp/requests"
  ( ensure_node_for 1.2.3 ) > "$ROOT/log" 2>&1 || actual_status=$?
  if [[ "$actual_status" != "$expected_status" || $(< "$ROOT/installs") != "$expected_installs" ||
        $(< "$ROOT/tmp/requests") != view ]]; then
    printf 'FAIL %s: status %s, installs [%s], npm requests [%s]\n%s\n' \
      "$name" "$actual_status" "$(< "$ROOT/installs")" "$(< "$ROOT/tmp/requests")" "$(< "$ROOT/log")" >&2
    exit 1
  fi
  printf 'PASS %s\n' "$name"
)

or_range='"^24.22.3 || >=26.13.1"'
test_case retain-supported 0 '' 26.14.0 24.24.0 "$or_range"
test_case reject-hole-use-pin 0 24.24.0 25.5.0 24.24.0 "$or_range"
test_case below-pin-use-pin 0 24.24.0 24.23.0 24.24.0 "$or_range"
test_case pin-incompatible-use-min 0 24.22.3 25.5.0 24.19.0 "$or_range"
test_case early-node26-use-min 0 24.22.3 26.0.0 24.19.0 "$or_range"
test_case node26-below-floor-use-min 0 24.22.3 26.13.0 24.19.0 "$or_range"
test_case strict-lower-bound 0 24.21.1 25.5.0 24.19.0 '">24.21.0 <25"'
test_case min-equals-existing 0 '' 22.1.0 24.24.0 '"22.1.x"'
test_case prerelease-not-implicitly-supported 0 24.24.0 26.14.0-rc.1 24.24.0 "$or_range"
test_case bootstrap-compatible 0 24.24.0 '' 24.24.0 "$or_range"
test_case bootstrap-then-replace 0 $'24.19.0\n24.22.3' '' 24.19.0 "$or_range"
test_case verify-replacement 1 24.24.0 25.5.0 24.24.0 "$or_range" '' 25.5.0
test_case reject-invalid-json 1 '' 24.24.0 24.24.0 '{bad'
test_case reject-invalid-range 1 '' 24.24.0 24.24.0 '"latest"'
test_case reject-blank-range 1 '' 24.24.0 24.24.0 '" "'
test_case reject-unavailable 1 '' 24.24.0 24.24.0 offline
test_case reject-unsatisfiable 1 '' 24.24.0 24.24.0 '">24 <24"'
test_case local-exact-target 0 '' 24.24.0 24.24.0 offline '{"version":"1.2.3","engines":{"node":"^24"}}'
test_case local-fallback-malformed-registry 0 '' 24.24.0 24.24.0 '[">=24"]' '{"version":"1.2.3","engines":{"node":"^24"}}'
test_case reject-local-other-version 1 '' 24.24.0 24.24.0 offline '{"version":"1.2.4","engines":{"node":"^24"}}'
test_case reject-local-invalid-range 1 '' 24.24.0 24.24.0 offline '{"version":"1.2.3","engines":{"node":"bogus"}}'
