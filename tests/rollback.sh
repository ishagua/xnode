#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
mkdir -p "$root"/{etc/systemd/system,usr/local/bin,var/backups}
sed -e '$d' -e "s|/etc/|$root/etc/|g;s|/usr/local/bin|$root/usr/local/bin|g;s|/var/backups|$root/var/backups|g;s|\$tmp/pkg/usr/bin|\$tmp/pkg/usr/bin|g" install.sh >"$root/functions"
cat >"$root/run" <<'RUN'
source "$1/functions"
tmp=$(mktemp -d "$1/tmp.XXXXXX")
trap cleanup EXIT
parse --panel https://example.org --token "$2" --node-id 1
render
mkdir -p "$tmp/pkg/usr/bin"
touch "$tmp/pkg/usr/bin/obfs-server" "$tmp/xboard-node"
systemctl(){
  case "$1" in
    show) echo 12;;
    start) [[ $2 != xboard-node || $FAIL == no ]];;
    is-active) [[ $2 != --quiet || $3 == obfs-server ]];;
    *) return 0;;
  esac
}
journalctl(){ echo "status 400 Server does not exist token=secret"; }
ss(){ if [[ $2 == "sport = :8080" ]]; then echo 0.0.0.0:8080; elif [[ $2 != *8080* ]]; then echo 'LISTEN 0 1 127.0.0.1:8388 0.0.0.0:* users:(("xboard-node",pid=12,fd=1))'; fi; }
curl(){ :; }
deploy
RUN
FAIL=no bash "$root/run" "$root" first
FAIL=no bash "$root/run" "$root" second
if FAIL=yes bash "$root/run" "$root" third; then exit 1; fi
creds=$root/etc/xboard-node/credentials.env
[[ $(stat -c %a "$creds") == 600 ]]
grep -qx XNODE_TOKEN=second "$creds"
echo 'rollback OK'
