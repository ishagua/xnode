#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
source <(sed -e '$d' -e "s|/proc/meminfo|$root/meminfo|g; s|/etc/fstab|$root/fstab|g; s|/swapfile|$root/swapfile|g; s|/\.xnode-swap|$root/.xnode-swap|g; s/count=1024 conv=excl/count=1 conv=excl/" install.sh)
printf 'MemTotal: 1048576 kB\nSwapTotal: 0 kB\n' >"$root/meminfo"
touch "$root/fstab"
df(){ echo 'root 5000 1000 4000'; }
stat(){ echo xfs; }
dd(){ command dd "$@" && [[ $mode != dd ]]; }
mkswap(){ [[ $mode != mkswap ]]; }
swapon(){ [[ $mode != swapon ]]; }
for mode in dd mkswap swapon; do
  swap_setup
  [[ ! -e $root/swapfile && ! -s $root/fstab ]]
  ! compgen -G "$root/.xnode-swap.*" || exit 1
done
mode=success
swap_setup
swap_setup
[[ $(command stat -c '%a %s' "$root/swapfile") == '600 1048576' ]]
[[ $(cat "$root/fstab") == "$root/swapfile none swap sw 0 0" ]]
echo OK
