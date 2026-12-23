#!/bin/sh
# Scope every operation to the caller's disposable registration directory.
set -eu
umask 077
host=$1 dir=$2
case "$host" in codex|agy|claude) ;; *) exit 2 ;; esac
case "$dir" in /*) ;; *) exit 2 ;; esac
app=$(CDPATH='' cd -P "$(dirname "$0")/.." && pwd)
base="$dir/hello-$host"
fragment="$base/hooks.json"
config_data() {
    awk -v app="$app" -v dir="$dir" -v host="$host" -v mode="$1" -f "$app/scripts/hook.awk" /dev/null
}
registered() { [ -f "$fragment" ] && [ "$(cat "$fragment")" = "$(config_data registration)" ]; }
lease() { [ -f "$base/expires" ] && [ "$(cat "$base/expires")" -gt "$(date +%s)" ]; }
running() { lease && [ -f "$base/enabled" ] && registered; }
gap() {
    [ -f "$1" ] || return 0
    case "$1" in
        *.active) dest="$1.$$.gap" ;;
        *) dest=${1%.ready}.gap ;;
    esac
    mv "$1" "$dest" && printf '%s' "$2" > "$base/failure"
}
stop_jobs() {
    rm -f "$base/enabled"
    for f in "$base"/*.active "$base"/*.ready; do gap "$f" "$1"; done
}
count_files() {
    n=0
    for f in "$base"/*."$1"; do [ ! -f "$f" ] || n=$((n+1)); done
    printf '%s' "$n"
}
report() {
    reg=false enabled=false pending=null failure='' last='' trigger=''
    registered && reg=true
    if running; then
        enabled=true
        pending=$(config_data pending 2>/dev/null) || pending=null
    fi
    if [ -f "$base/failure" ]; then failure=$(cat "$base/failure"); fi
    if [ -f "$base/last" ]; then last=$(cat "$base/last"); fi
    if [ -f "$base/trigger" ]; then trigger=$(cat "$base/trigger"); fi
    printf '{"host":"%s","registered":%s,"enabled":%s,"trust":"unknown","unobserved":"unknown","attempts":%s,"backlog":%s,"waiting":%s,"success":%s,"gaps":%s,"pending":%s,"failure":"%s","last_success":"%s","last_trigger":"%s"}\n' \
        "$host" "$reg" "$enabled" "$(count_files attempt)" "$(count_files ready)" "$(count_files active)" \
        "$(count_files done)" "$(count_files gap)" "$pending" "$failure" "$last" "$trigger"
}
drain() {
    lock="$base/worker.lock"
    if ! mkdir "$lock" 2>/dev/null; then
        [ -f "$lock/pid" ] || return 0
        owner=$(cat "$lock/pid")
        case "$owner" in ''|*[!0-9]*) return 0 ;; esac
        if kill -0 "$owner" 2>/dev/null; then return 0; fi
        mkdir "$base/recover.lock" 2>/dev/null || return 0
        if [ "$(cat "$lock/pid")" != "$owner" ]; then rmdir "$base/recover.lock"; return 0; fi
        printf '%s' "$$" > "$lock/pid"
        rmdir "$base/recover.lock"
    else
        printf '%s' "$$" > "$lock/pid"
    fi
    trap 'rm -f "$lock/pid"; rmdir "$lock"' EXIT
    for slot in "$base"/*.active; do
        [ -f "$slot" ] || continue
        [ -z "$(find "$slot" -mmin +4 -print)" ] || gap "$slot" missing_stop
    done
    for job in "$base"/*.ready; do
        [ -f "$job" ] && running || continue
        key=${job%.ready}
        name=${key##*/}; sid=${name%.*}; turn=${name##*.}
        case "$sid$turn" in *[!a-zA-Z0-9_-]*) continue ;; esac
        if [ -d "$key" ] && [ ! -L "$key" ]; then
            rm -f "$key/request.json" "$key/timeout"
            rmdir "$key" || { gap "$job" interrupted; continue; }
        fi
        reason=interrupted
        for i in 1 2; do
            [ -f "$job" ] || break
            [ ! -f "$key.$i.attempt" ] || continue
            if [ "$(count_files attempt)" -ge 32 ]; then reason=quota; break; fi
            : > "$key.$i.attempt"
            rc=0
            sh "$app/scripts/hook.sh" "$host" "$dir" worker "$sid" "$turn" </dev/null >/dev/null 2>&1 || rc=$?
            case "$rc" in
                0) if [ -f "$job" ]; then mv "$job" "$key.done"; date -u +%FT%TZ > "$base/last"; fi; break ;;
                75) reason=transient ;;
                124) reason=timeout ;;
                65) reason=invalid_output; break ;;
                *) reason=authorization_or_source; break ;;
            esac
            if [ "$i" = 1 ]; then sleep 1; fi
        done
        gap "$job" "$reason"
    done
}
if [ -f "$base/expires" ] && ! lease; then
    stop_jobs expired
    rm -f "$dir/approved.txt"
fi
valid_binding() {
    [ ! -f "$base/closed" ] && [ -f "$dir/approved.txt" ] && config_data config >/dev/null 2>&1
}
case "$3" in
    managed|worker) return 0 ;;
esac
if running && ! valid_binding; then stop_jobs authorization_or_source; fi
case "$3" in
    register)
        valid_binding || exit 2
        [ ! -f "$base/expires" ] || lease || exit 2
        mkdir -p "$base"
        if [ -f "$fragment" ]; then registered || exit 2; fi
        config_data registration > "$fragment.tmp"
        mv "$fragment.tmp" "$fragment"
        if [ ! -f "$base/expires" ]; then printf '%s' "$(($(date +%s)+3600))" > "$base/expires"; fi
        if ! running; then printf '%s-%s' "$(date +%s)" "$$" > "$base/enabled"; fi ;;
    pause) stop_jobs paused ;;
    close)
        [ -f "$base/expires" ] || exit 2
        stop_jobs closed
        : > "$base/closed"
        rm -f "$dir/approved.txt" ;;
    resume) lease && registered || exit 2
        if valid_binding && ! running; then printf '%s-%s' "$(date +%s)" "$$" > "$base/enabled"; fi ;;
    drain) drain ;;
    unregister)
        [ -f "$base/expires" ] || exit 2
        stop_jobs unregistered
        if registered; then rm -f "$fragment"; fi
        rm -f "$dir/approved.txt" ;;
    status) ;;
    *) exit 2 ;;
esac
report
