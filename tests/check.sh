#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash -n install.sh
source <(sed '$d' install.sh)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
for v in ubuntu:20.04 ubuntu:22.04 ubuntu:24.04 debian:12 debian:13; do supported "${v%:*}" "${v#*:}"; done
if supported debian 11; then exit 1; fi
args=(--panel https://example.org --token fake --node-id 5)
for bad in '--node-id 0' '--node-id -1' '--panel http://example.org' '--kernel test' '--token' '--unknown'; do
  if bash install.sh "${args[@]}" $bad >/dev/null 2>&1; then exit 1; fi
done
parse "${args[@]}"
[[ $kernel == xray ]]
render
grep -q 'XNODE_TOKEN=fake' "$tmp/credentials.env"
if grep -q fake "$tmp/config.yml"; then exit 1; fi
if [[ $# == 0 ]]; then echo OK; exit; fi
bin=$(realpath "$1")
python3 tests/panel.py >"$tmp/requests" 2>&1 &
server=$!
pid=
trap 'kill "$server" ${pid:-} 2>/dev/null || true; rm -rf "$tmp"' EXIT
sleep 1
kill -0 "$server"
for k in xray singbox; do
  parse "${args[@]}" --kernel "$k"
  panel=http://127.0.0.1:19091
  render
  (cd "$tmp"; export XNODE_TOKEN=fake; exec "$bin" -c config.yml) >"$tmp/$k.log" 2>&1 &
  pid=$!
  sleep 2
  cat "$tmp/$k.log"
  kill -0 "$pid"
  expected_pid=$pid
  systemctl(){ echo "$expected_pid"; }
  backend_ready
  ss -Hlntp 'sport = :8388' | grep -F '127.0.0.1:8388' | grep -F "pid=$pid,"
  [[ -z $(ss -Hlnt 'sport = :18080') ]]
  kill "$pid"
  wait "$pid" || :
  pid=
done
grep -q 'token=fake' "$tmp/requests"
if grep -q "node_type=" "$tmp/requests"; then exit 1; fi
echo OK
