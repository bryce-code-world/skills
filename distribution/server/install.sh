#!/bin/sh
set -eu
umask 077
app_id=${1:?AppID required}
case "$app_id" in wx????????????????) ;; *) echo 'Invalid AppID' >&2; exit 1;; esac
target=/opt/wechat-draft-service
unit=/etc/systemd/system/wechat-drafts.service
if { [ -e "$target" ] || [ -e "$unit" ]; } && [ ! -f "$target/.managed-by-distribution" ]; then
  echo 'Existing unmanaged deployment; refusing to overwrite' >&2
  exit 1
fi
work=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
case "$work" in /tmp/wechat-draft-deploy-*) ;; *) echo 'Unexpected staging directory' >&2; exit 1;; esac
cleanup() {
  rm -f -- "$work/wechat-drafts" "$work/wechat-drafts.service" "$work/install.sh"
  rmdir -- "$work"
}
trap cleanup EXIT
python3 - "$app_id" <<'PY'
import os,secrets,sys
file='/etc/wechat-drafts.env'
if not os.path.exists(file):
    with open(file,'x',encoding='utf-8') as stream:
        stream.write('WECHAT_APP_ID='+sys.argv[1]+'\nWECHAT_APP_SECRET=\nWECHAT_SERVICE_KEY='+secrets.token_hex(32)+'\n')
values=dict(line.strip().split('=',1) for line in open(file,encoding='utf-8') if '=' in line and not line.startswith('#'))
if values.get('WECHAT_APP_ID')!=sys.argv[1]:
    raise SystemExit('Configured account differs from deployment target')
os.chmod(file,0o600)
PY
install -d -m 0755 "$target"
touch "$target/.managed-by-distribution"
if [ -f "$target/wechat-drafts" ]; then cp -p "$target/wechat-drafts" "$target/wechat-drafts.previous"; fi
install -m 0755 "$work/wechat-drafts" "$target/wechat-drafts"
install -m 0644 "$work/wechat-drafts.service" "$unit"
systemctl daemon-reload
systemctl enable wechat-drafts.service
systemctl restart wechat-drafts.service
systemctl is-active wechat-drafts.service
python3 - <<'PY'
import json,time,urllib.request
for attempt in range(20):
    try:
        with urllib.request.urlopen('http://127.0.0.1:8873/healthz',timeout=2) as response:
            health=json.load(response)
        if health.get('status')=='ok':
            print(json.dumps(health))
            break
    except (OSError,ValueError):
        pass
    time.sleep(0.2)
else:
    raise SystemExit('Service health check failed')
PY
