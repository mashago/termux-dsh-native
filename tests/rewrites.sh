#!/usr/bin/env bash
# Verify every supported rewrite set against real npm packages.
set -euo pipefail

project="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
tmp_parent="$(cd "${TMPDIR:-/tmp}" && pwd -P)"
tmp="$(mktemp -d "$tmp_parent/termux-dsh-rewrites.XXXXXXXX")"

cleanup() {
  case "$tmp" in
    "$tmp_parent"/termux-dsh-rewrites.????????) rm -rf -- "$tmp" ;;
  esac
}
trap cleanup EXIT

command -v node >/dev/null 2>&1 || { echo 'node is required' >&2; exit 1; }
command -v npm >/dev/null 2>&1 || { echo 'npm is required' >&2; exit 1; }

versions="$(node - "$project/rewrites/sets" <<'JS'
const fs = require('node:fs')
const path = require('node:path')
const dir = process.argv[2]
let defaults = 0
const versions = []
for (const name of fs.readdirSync(dir)) {
  const file = path.join(dir, name, 'manifest.json')
  if (!fs.existsSync(file)) continue
  const manifest = JSON.parse(fs.readFileSync(file, 'utf8'))
  versions.push(...(manifest.versions ?? []))
  if (manifest.default === true) defaults += 1
}
if (defaults !== 1) {
  console.error(`expected exactly one default rewrite set, found ${defaults}`)
  process.exit(1)
}
console.log([...new Set(versions)]
  .sort((a, b) => a.localeCompare(b, undefined, { numeric: true }))
  .join('\n'))
JS
)"

pack() {
  local version="$1"
  local pkg
  shift
  mkdir -p "$tmp/packs-$version"
  for pkg in "$@"; do
    npm pack --ignore-scripts --silent --pack-destination "$tmp/packs-$version" \
      "$pkg@$version" >/dev/null
  done
}

unpack() {
  local version="$1"
  local name="$2"
  local destination="$3"
  mkdir -p "$destination"
  tar -xzf "$tmp/packs-$version/deepseek-ai-$name-$version.tgz" \
    -C "$destination" --strip-components=1
}

check_fixture() {
  local version="$1"
  local layout="$2"
  local root="$tmp/root-$version-$layout"
  local modules="$root/work/node_modules/@deepseek-ai"
  local attachment_file="$modules/dsh-attachment-local/lib/index.js"
  local token_file
  local show

  mkdir -p "$modules"
  unpack "$version" dsh "$modules/dsh"
  unpack "$version" dsh-attachment-local "$modules/dsh-attachment-local"

  case "$layout" in
    old)
      unpack "$version" dsh-client-connection "$modules/dsh-client-connection"
      token_file="$modules/dsh-client-connection/lib/index.js"
      ;;
    nested)
      unpack "$version" dsh-web-app "$modules/dsh-web-app"
      token_file="$modules/dsh-web-app/node_modules/@deepseek-ai/dsh-host-authentication-token"
      unpack "$version" dsh-host-authentication-token "$token_file"
      token_file="$token_file/lib/index.js"
      ;;
    hoisted)
      unpack "$version" dsh-web-app "$modules/dsh-web-app"
      unpack "$version" dsh-host-authentication-token "$modules/dsh-host-authentication-token"
      token_file="$modules/dsh-host-authentication-token/lib/index.js"
      ;;
  esac

  show="$(cd "$project" && node rewrites/apply-rewrites.mjs "$root" --show-set)"
  printf '%s\n' "$show"
  grep -Fq "$version" <<<"$show"
  (cd "$project" && node rewrites/apply-rewrites.mjs "$root" --dry-run)
  (cd "$project" && node rewrites/apply-rewrites.mjs "$root")
  (cd "$project" && node rewrites/apply-rewrites.mjs "$root" --check-only)

  grep -q 'process\.env\.DSH_WEB_TOKEN' "$token_file"
  grep -q 'dsh-termux-native-fixed-token' "$token_file"
  grep -q 'dsh-termux-native-att-durability-v2' "$attachment_file"
  node - "$root/rewrites-state.json" "$version" <<'JS'
const fs = require('node:fs')
const [file, version] = process.argv.slice(2)
const state = JSON.parse(fs.readFileSync(file, 'utf8'))
if (state.version !== version || state.set !== version) {
  console.error(`rewrites-state mismatch for ${version}:`, state)
  process.exit(1)
}
JS
  printf 'PASS %s (%s)\n' "$version" "$layout"
}

for version in $versions; do
  case "$version" in
    0.2.2-*)
      pack "$version" \
        @deepseek-ai/dsh \
        @deepseek-ai/dsh-client-connection \
        @deepseek-ai/dsh-attachment-local
      check_fixture "$version" old
      ;;
    *)
      pack "$version" \
        @deepseek-ai/dsh \
        @deepseek-ai/dsh-web-app \
        @deepseek-ai/dsh-host-authentication-token \
        @deepseek-ai/dsh-attachment-local
      check_fixture "$version" nested
      check_fixture "$version" hoisted
      ;;
  esac
done
