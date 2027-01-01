#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/etc/sysctl.d"
sed -e '$d' -e "s|/etc/sysctl|$tmp/etc/sysctl|g;s|/run/sysctl|$tmp/run/sysctl|g;s|/usr/local/lib/sysctl|$tmp/local/sysctl|g;s|/usr/lib/sysctl|$tmp/usr/sysctl|g;s| /lib/sysctl| $tmp/lib/sysctl|g;s|/proc/sys/net/ipv4/tcp_available_congestion_control|$tmp/available|g" install.sh >"$tmp/functions"
source "$tmp/functions"
modprobe(){ :; }
sysctl(){ if [[ $1 == -n ]]; then echo 0; else [[ $1 == -w ]]; fi; }
echo bbr >"$tmp/available"
dir=$tmp/etc/sysctl.d
provider=$dir/99-nokvm-base.conf
managed=$dir/99-zz-xnode.conf
tune
[[ $(wc -l <"$managed") == 5 ]]
sed 's/fastopen = 0/fastopen = 3/' "$managed" >"$provider"
echo 'vm.swappiness = 10' >>"$provider"
cp "$provider" "$tmp/before"
tune
[[ ! -e $managed ]]
diff <(sed 's/fastopen = 3/fastopen = 0/' "$tmp/before") "$provider"
cmp "$tmp/before" "$provider".bak.*
tune
[[ ! -e $managed && $(find "$dir" -name '*.bak.*'|wc -l) == 2 ]]
sed -i '/tcp_syncookies/d' "$provider"
tune
[[ $(cat "$managed") == 'net.ipv4.tcp_syncookies = 1' ]]
echo OK
