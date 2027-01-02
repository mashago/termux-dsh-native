#!/usr/bin/env bash
# Exercises the launcher through status without a real service or network.
set -euo pipefail

project="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
fixture="$(mktemp -d -t termux-dsh-login-url.XXXXXXXX)"
fixture="$(cd -- "$fixture" && pwd -P)"
cleanup() {
  [ "$(realpath -- "$fixture")" = "$fixture" ] && [[ ${fixture##*/} == termux-dsh-login-url.* ]] && rm -rf -- "$fixture"
}
trap cleanup EXIT

export HOME="$fixture/home" PREFIX="$fixture/prefix" DSH_ROOT="$fixture/root"
export SVDIR="$fixture/service" LOGDIR="$fixture/log" DSH_PORT=43210 DSH_WORKSPACE="$HOME"
export PATH="$PREFIX/bin:$PATH"
log="$LOGDIR/sv/dsh-web"
mkdir -p "$HOME/.local/bin" "$PREFIX/bin" "$DSH_ROOT/etc" "$SVDIR/dsh-web" "$log"

printf '#!%s\nexit 99\n' "$BASH" > "$HOME/.local/bin/dsh"
printf '#!%s\n[[ $1 == status && $2 == dsh-web ]] || exit 99\nprintf "%%s\\n" "run: dsh-web: (pid 123) 1s"\n' "$BASH" > "$PREFIX/bin/sv"
printf '#!%s\nprintf 200\n' "$BASH" > "$PREFIX/bin/curl"
chmod +x "$HOME/.local/bin/dsh" "$PREFIX/bin/sv" "$PREFIX/bin/curl"

status_line='dsh web: service=dsh-web running http=200 auto_start=enabled'
expect_url() {
  local label="$1" url="${2:-}" expected="$status_line" actual
  if [ -n "$url" ]; then
    expected+=$'\n'"URL: $url"
  fi
  actual="$(bash "$project/start_dsh.sh" status 2>&1)"
  if [ "$actual" != "$expected" ]; then
    printf 'not ok: %s\nexpected: %s\nactual:   %s\n' "$label" "$expected" "$actual" >&2
    exit 1
  fi
  printf 'ok: %s\n' "$label"
}

old="$log/@400000000000000000000001.s"
new="$log/@400000000000000000000002.s"
ignored="$log/@400000000000000000000003.u"
compressed="$log/@400000000000000000000004.s.gz"
url='http://192.0.2.1:43210/?token='
expect_url 'no token file or logs: no URL'

printf 'timestamp dsh web: %s\n' "${url}old" > "$old"
printf 'timestamp dsh web: %s\n' "${url}new-first" "${url}new-last" > "$new"
printf 'timestamp dsh web: %s\n' "${url}ignored" > "$ignored"
# Use a plain-text decoy so an overly broad glob is detectable.
printf 'timestamp dsh web: %s\n' "${url}ignored-compressed" > "$compressed"
touch -t 202001010000 "$new"
touch -t 202101010000 "$old"
expect_url 'missing current: last URL in archive with newest filename, not mtime' "${url}new-last"

printf 'other message\n' > "$log/current"
expect_url 'rotation: current without a URL falls back to archived startup line' "${url}new-last"

printf 'timestamp dsh web: %s\n' "${url}current-first" "${url}current-last" > "$log/current"
expect_url 'current takes precedence and last startup line wins' "${url}current-last"

printf '%s\n' 'synthetic-fixed' > "$DSH_ROOT/etc/web-token"
printf 'timestamp dsh web: %s\n' "${url}synthetic-fixed" "${url}synthetic-fixed-extra" > "$log/current"
expect_url 'fixed token: skip a stale later line in current' "${url}synthetic-fixed"

printf 'timestamp dsh web: %s\n' "${url}synthetic-fixed-extra" > "$log/current"
printf 'timestamp dsh web: %s\n' "${url}stale-new" > "$new"
printf 'timestamp dsh web: %s\n' "${url}synthetic-fixed&from=archive" > "$old"
before="$(cksum "$log"/*)"
expect_url 'fixed token: skip current and newer archive with stale tokens' "${url}synthetic-fixed&from=archive"
[ "$(cksum "$log"/*)" = "$before" ]

printf 'timestamp dsh web: %s\n' "${url}stale-old&note=synthetic-fixed" > "$old"
printf 'timestamp dsh web: %s\n' "${url}synthetic-fixed" > "$ignored"
expect_url 'fixed token: localhost fallback when no eligible log matches' 'http://127.0.0.1:43210/?token=synthetic-fixed'

: > "$DSH_ROOT/etc/web-token"
: > "$log/current"
: > "$old"
: > "$new"
expect_url 'ignore unprocessed and compressed archives when no fixed token is available'
