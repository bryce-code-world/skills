#!/bin/sh
# Fail open for the host, closed for extraction. Trusted local harness only.
set -eu
umask 077
export LC_ALL=C
exec 2>/dev/null
trap 'exit 0' EXIT
[ -z "${HELLO_INTERNAL:-}" ] || exit
host=$1 dir=$2
case "$host" in codex|agy|claude) ;; *) exit ;; esac
case "$dir" in /*) ;; *) exit ;; esac
app=$(CDPATH='' cd -P "$(dirname "$0")/.." && pwd)
store="$app/scripts/profile_store.sh"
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
meta=$(parse event)
stamp=$(seal)
[ "${#stamp}" = 128 ] || exit
read -r event sid turn <<EOF
$meta
EOF
prefix="$dir/$host-$sid"
slot="$prefix.active"
case "$event" in
    cancel) rm -f "$slot"; exit ;;
    UserPromptSubmit)
        [ ! -f "$prefix.$turn.claim" ] || exit
        printf '%s %s\n' "$turn" "$stamp" > "$slot.$$"
        mv "$slot.$$" "$slot"
        exit ;;
    Stop) ;;
    *) exit ;;
esac
read -r pending signature < "$slot"
[ "$host" != agy ] || turn=$pending
case "$turn" in ''|*[!a-zA-Z0-9_-]*) exit ;; esac
[ "$turn" = "$pending" ] && [ "$signature" = "$stamp" ] || exit
work="$prefix.$turn"
ln "$slot" "$work.claim" || exit
rm -f "$slot"
mkdir "$work"
cd "$work"
trap 'rm -f "$work/request.json"; rmdir "$work" || :; exit 0' EXIT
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
[ "$stamp" = "$(seal)" ] && [ "$versions" = "$(status)" ] || exit
result=$(printf '%s\n' "$message" | HELLO_INTERNAL=1 "$cli" "$@")
if [ "$host" = agy ]; then result=$(printf '%s\n' "$result" | tail -n 1); fi
read -r pv pr <<EOF
$versions
EOF
[ "$stamp" = "$(seal)" ] && [ "$versions" = "$(status)" ] || exit
printf '%s\n' "$result" | parse request -v pv="$pv" -v pr="$pr" -v locator="$host/$sid/$turn" > request.json
sh "$store" journal --root "$root" --input "$work/request.json" --confirmed >/dev/null
