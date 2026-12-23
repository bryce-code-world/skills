#!/bin/sh
# Fail open for the host, closed for extraction. Trusted local harness only.
set -eu
umask 077
export LC_ALL=C
exec 2>/dev/null
mode_arg=${3:-}
rc=1
finish() {
    if [ "$mode_arg" = worker ]; then exit "$rc"; fi
    exit 0
}
trap finish EXIT
[ -z "${HELLO_INTERNAL:-}" ] || exit
host=$1 dir=$2
case "$host" in codex|agy|claude) ;; *) exit ;; esac
case "$dir" in /*) ;; *) exit ;; esac
app=$(CDPATH='' cd -P "$(dirname "$0")/.." && pwd)
store="$app/scripts/profile_store.sh"
if [ -n "$mode_arg" ]; then
    case "$mode_arg" in worker|managed) ;; *) exit ;; esac
    . "$app/scripts/runtime.sh"
    running || exit
fi
parse() {
    mode=$1
    shift
    awk -v mode="$mode" -v app="$app" -v dir="$dir" -v host="$host" "$@" -f "$app/scripts/hook.awk"
}
status() { sh "$store" status </dev/null | parse status; }
seal() {
    if command -v sha256sum >/dev/null; then
        sha256sum "$dir/grant.json" "$dir/approved.txt"
    elif command -v shasum >/dev/null; then
        shasum -a 256 "$dir/grant.json" "$dir/approved.txt"
    else
        for f in "$dir/grant.json" "$dir/approved.txt"; do openssl dgst -sha256 -r "$f"; done
    fi | awk '{printf "%s",$1}'
}
config=$(parse config)
cli=$(printf '%s\n' "$config" | sed -n '1p')
root=$(printf '%s\n' "$config" | sed -n '2p')
[ "$(dirname "$cli")" = "$dir" ] && [ -x "$cli" ] && [ -n "$root" ] || exit
versions=$(status)
session=$(printf '%s\n' "$config" | sed -n '3p')
dispatch=$(printf '%s\n' "$config" | sed -n '4p')
limit=$(printf '%s\n' "$config" | sed -n '5p')
if [ "$mode_arg" = worker ]; then
    [ "$session" = "$4" ] || exit
    meta="Stop $4 $5"
else meta=$(parse event); fi
stamp=$(seal)
[ "${#stamp}" = 128 ] || exit
read -r event sid turn <<EOF
$meta
EOF
prefix="$dir/$host-$sid"
if [ -n "$mode_arg" ]; then
    prefix="$base/$sid"
    epoch=$(cat "$base/enabled")
    stamp="$stamp$epoch"
    if [ "$mode_arg" = managed ]; then date -u +%FT%TZ > "$base/trigger"; fi
fi
slot="$prefix.active"
case "$event" in
    cancel) if [ -n "$mode_arg" ]; then gap "$slot" interrupted; else rm -f "$slot"; fi; exit ;;
    UserPromptSubmit)
        if [ -n "$mode_arg" ]; then
            for ext in ready done gap; do [ ! -f "$prefix.$turn.$ext" ] || exit; done
            if [ -f "$slot" ] && [ "$(cat "$slot")" != "$turn $stamp" ]; then gap "$slot" missing_stop; fi
        fi
        [ ! -f "$prefix.$turn.claim" ] || exit
        printf '%s %s\n' "$turn" "$stamp" > "$slot.$$"
        mv "$slot.$$" "$slot"
        exit ;;
    Stop) ;;
    *) exit ;;
esac
if [ "$mode_arg" = worker ]; then slot="$prefix.$turn.ready"; fi
read -r pending signature < "$slot"
[ "$host" != agy ] || turn=$pending
case "$turn" in ''|*[!a-zA-Z0-9_-]*) exit ;; esac
[ "$turn" = "$pending" ] && [ "$signature" = "$stamp" ] || exit
work="$prefix.$turn"
case "$mode_arg" in
    managed)
        ln "$slot" "$work.ready" || exit
        rm -f "$slot"
        if [ "$dispatch" != manual ]; then
            nohup sh "$app/scripts/runtime.sh" "$host" "$dir" drain </dev/null >/dev/null 2>&1 &
        fi
        exit ;;
    worker) ;;
    *) ln "$slot" "$work.claim" || exit; rm -f "$slot" ;;
esac
mkdir "$work"
cd "$work"
trap 'rm -f "$work/request.json" "$work/timeout"; rmdir "$work" || :; finish' EXIT
schema="$app/assets/extraction.schema.json"
case "$host" in
    codex) set -- exec --ephemeral --ignore-user-config --sandbox read-only --skip-git-repo-check --output-schema "$schema" - ;;
    agy) set -- -p --input-format stream-json --output-format stream-json --json-schema "$schema" --sandbox --disable-slash-commands ;;
    claude) set -- -p --bare --tools '' --no-session-persistence --output-format json --json-schema "$(tr -d '\n' < "$schema")" ;;
esac
message=$({
    sed -n '/^>/p' "$app/references/extraction.md"
    sed -n '/^| [0-9][0-9]\.[0-9][0-9] /p' "$app/assets/profile-templates/target-package/主题覆盖矩阵.md"
} | parse message)
authorized() {
    if [ "$mode_arg" = worker ]; then
        running && [ -f "$slot" ] && [ "$stamp" = "$(seal)$(cat "$base/enabled")" ] || return 1
    else [ "$stamp" = "$(seal)" ] || return 1; fi
    [ "$versions" = "$(status)" ]
}
extract() {
    HELLO_INTERNAL=1 "$cli" "$@" <&3 &
    child=$!
    (sleep "$limit"; if kill -0 "$child" 2>/dev/null; then
        : > "$work/timeout"; kill -KILL "$child" 2>/dev/null || :
    fi) </dev/null >/dev/null 2>&1 3<&- &
    timer=$!
    code=0
    wait "$child" || code=$?
    kill "$timer" 2>/dev/null || :
    if [ -f "$work/timeout" ]; then return 124; fi
    return "$code"
}
authorized || exit
result=$(printf '%s\n' "$message" | extract "$@" 3<&0) || {
    code=$?
    case "$code" in 75|124) rc=$code ;; *) rc=65 ;; esac
    exit
}
if [ "$host" = agy ]; then result=$(printf '%s\n' "$result" | tail -n 1); fi
read -r pv pr <<EOF
$versions
EOF
authorized || exit
rc=65
printf '%s\n' "$result" | parse request -v pv="$pv" -v pr="$pr" -v locator="$host/$sid/$turn" > request.json
if [ -s request.json ]; then
    sh "$store" journal --root "$root" --input "$work/request.json" --confirmed >/dev/null
fi
rc=0
