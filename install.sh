#!/usr/bin/env bash
set +x
set -Eeuo pipefail
die(){ echo "错误 $*" >&2; exit 1; }
warn(){ echo "提示 $*" >&2; }
supported(){
  case "$1:$2" in ubuntu:20.04|ubuntu:22.04|ubuntu:24.04|debian:12|debian:13) return 0;; *) return 1;; esac
}
parse(){
  panel= token= node= kernel=xray
  while (( $# )); do
    case "$1" in
      -h|--help) echo 'bash install.sh --tune-only 或 bash install.sh --panel https://example.org --token TOKEN [--node-id ID] [--kernel xray|singbox]'; exit;;
      --panel|--token|--node-id|--kernel)
        [[ $# -ge 2 && $2 != --* && -n $2 ]] || die "$1 缺少值"
        case "$1" in
          --panel) panel=${2%/};; --token) token=$2;; --node-id) node=$2;; --kernel) kernel=$2;;
        esac
        shift 2;;
      *) die '未知参数，请查看 --help';;
    esac
  done
  [[ $panel =~ ^https://[a-zA-Z0-9.-]+(:[0-9]+)?(/[a-zA-Z0-9._/-]*)?$ ]] || die '请提供有效的 HTTPS 面板地址'
  [[ $token =~ ^[a-zA-Z0-9_./+=:@%-]+$ ]] || die '缺少密钥或含不支持的字符'
  [[ $kernel == xray || $kernel == singbox ]] || die '内核须为 xray 或 singbox'
  if [[ -z $node ]]; then
    read -rp '请输入节点 ID：' node </dev/tty || die '无终端，请指定 --node-id'
  fi
  [[ $node =~ ^[1-9][0-9]{0,8}$ ]] || die '节点 ID 应为正整数'
}
fetch(){
  curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 --connect-timeout 12 --max-time 240 "$1" -o "$2"
  echo "$3  $2" | sha256sum -c -
}
deps(){
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -q
  apt-get install -qy --no-install-recommends ca-certificates curl nginx iproute2 procps kmod tzdata libcork16 libev4
  fetch https://deb.debian.org/debian/pool/main/s/simple-obfs/simple-obfs_0.0.5-6_amd64.deb "$tmp/obfs.deb" 4eb944e0c4899963ccb3eb9e01fa263e39ba00aca857aeed151c0ec003cd884f
  dpkg-deb -x "$tmp/obfs.deb" "$tmp/pkg"
  ldd "$tmp/pkg/usr/bin/obfs-server" >"$tmp/libs"
  if grep -q 'not found' "$tmp/libs"; then die 'obfs-server 依赖不完整'; fi
}
clock_setup(){
  timedatectl set-timezone Asia/Hong_Kong
  if ! systemctl is-active --quiet chrony && ! systemctl is-active --quiet ntp && ! systemctl is-active --quiet ntpsec; then
    if ! timedatectl set-ntp true; then
      apt-get install -qy --no-remove chrony
      systemctl enable --now chrony
    fi
  fi
  timedatectl show -p NTPSynchronized
}
tune(){
  local f=/etc/sysctl.d/99-zz-xnode.conf
  local old=/etc/sysctl.d/99-custom.conf
  [[ ! -L $f ]] || die "拒绝覆盖符号链接 $f"
  if [[ -f $old && ! -L $old ]]; then
    case $(sha256sum "$old" | cut -d' ' -f1) in
      2a2205ba4c6bc4800dac849762bef5359d66c46572dd73a3092a48f3a1248b96|b0a615c27263c095a68283f8932f8de6f54c9e0546296c2e21ef1bc1cffb38d0)
        mv "$old" "$old.xnode-$(date +%s).bak"
        if [[ $(sysctl -n fs.file-max) == 51200 ]]; then sysctl -w fs.file-max=1048576; fi
        warn '已备份旧版配置，部分旧参数将在重启后恢复系统默认值';;
      *) warn '保留自定义 99-custom.conf，请检查是否与新参数冲突';;
    esac
  fi
  modprobe tcp_bbr 2>/dev/null || :
  modprobe sch_fq 2>/dev/null || :
  {
    echo 'net.ipv4.tcp_fastopen = 0'
    echo 'net.ipv4.tcp_syncookies = 1'
    echo 'net.ipv4.tcp_mtu_probing = 1'
    if grep -qw bbr /proc/sys/net/ipv4/tcp_available_congestion_control; then
      echo 'net.ipv4.tcp_congestion_control = bbr'
      if [[ -d /sys/module/sch_fq ]] || modprobe sch_fq 2>/dev/null; then echo 'net.core.default_qdisc = fq'; fi
    fi
  } >"$tmp/sysctl"
  local base=/etc/sysctl.d/99-nokvm-base.conf path name key eq value save stage
  local -A seen=() existing=()
  if [[ -f $f ]] && grep -Evq '^(net.ipv4.tcp_(fastopen = 0|syncookies = 1|mtu_probing = 1|congestion_control = bbr)|net.core.default_qdisc = fq)$' "$f"; then
    die "$f 含自定义内容，请先检查"
  fi
  if [[ -f $base && ! -L $base ]] && grep -Eq '^[[:space:]]*net\.ipv4\.tcp_fastopen[[:space:]]*=[[:space:]]*3[[:space:]]*$' "$base"; then
    save=$(mktemp "$base.bak.XXXXXXXX")
    cp -p "$base" "$save"
    sed -Ei '/^[[:space:]]*net\.ipv4\.tcp_fastopen[[:space:]]*=[[:space:]]*3[[:space:]]*$/s/3([[:space:]]*)$/0\1/' "$base"
    echo "已关闭 NoKVM Fast Open，备份 $save"
  fi
  for path in /etc/sysctl.d/*.conf /run/sysctl.d/*.conf /usr/local/lib/sysctl.d/*.conf /usr/lib/sysctl.d/*.conf /lib/sysctl.d/*.conf; do
    [[ -e $path || -L $path ]] || continue
    name=${path##*/}
    [[ -z ${seen[$name]+x} ]] || continue
    seen[$name]=1
    [[ $path != "$f" && -f $path && ! $path -ef $f ]] || continue
    printf '%s\n' "$path"
  done >"$tmp/paths"
  awk -F/ '{print $NF "/" $0}' "$tmp/paths" | LC_ALL=C sort | cut -d/ -f2- >"$tmp/ordered"
  if [[ -f /etc/sysctl.conf ]]; then echo /etc/sysctl.conf >>"$tmp/ordered"; fi
  while read -r key value; do existing[$key]=$value; done < <(
    while IFS= read -r path; do
      awk -F= '{
        gsub(/[[:space:]]/,"",$1); sub(/^-/,"",$1); gsub("/",".",$1)
        if ($1 ~ /^net\.(ipv4\.tcp_(fastopen|syncookies|mtu_probing|congestion_control)|core\.default_qdisc)$/) {
          sub(/[;#].*/,"",$2); gsub(/[[:space:]]/,"",$2); print $1,$2
        }
      }' "$path"
    done <"$tmp/ordered"
  )
  : >"$tmp/needed"
  while read -r key eq value; do
    if [[ ${existing[$key]:-} != "$value" ]]; then
      echo "$key = $value" >>"$tmp/needed"
    fi
  done <"$tmp/sysctl"
  while read -r key eq value; do
    if [[ $(sysctl -n "$key") != "$value" ]]; then sysctl -w "$key=$value"; fi
  done <"$tmp/sysctl"
  if ! cmp -s "$tmp/needed" "$f"; then
    if [[ -f $f ]]; then
      save=$(mktemp "$f.bak.XXXXXXXX")
      cp -p "$f" "$save"
      echo "已备份 $save"
    fi
    if [[ -s $tmp/needed ]]; then
      stage=$(mktemp "$f.tmp.XXXXXXXX")
      install -m644 "$tmp/needed" "$stage"
      mv "$stage" "$f"
    elif [[ -f $f ]]; then
      unlink "$f"
    fi
  fi
  [[ $(sysctl -n net.ipv4.tcp_fastopen) == 0 ]] || die 'TCP Fast Open 未关闭'

}
swap_setup(){
  if awk '/MemTotal:/{m=$2}/SwapTotal:/{s=$2} END{exit !(m>0 && m<2097152 && s==0)}' /proc/meminfo &&
     [[ ! -e /swapfile && ! -L /swapfile && $(df -Pm / | awk 'END{print $4}') -gt 2048 ]] &&
     [[ $(stat -f -c %T /) =~ ^(ext2/ext3|xfs)$ ]] &&
     ! awk '$1 !~ /^#/ && $3=="swap"{s=1} END{exit !s}' /etc/fstab; then
    local stage
    if ! stage=$(mktemp -d /.xnode-swap.XXXXXXXX); then
      warn '无法创建 Swap 临时目录，继续安装'
      return 0
    fi
    # Prepare on the same filesystem and publish without replacing an existing path.
    if (umask 077; dd if=/dev/zero of="$stage/file" bs=1M count=1024 conv=excl status=none) &&
       mkswap "$stage/file" && ln -T "$stage/file" /swapfile; then
      unlink "$stage/file" || warn '无法清理 Swap 临时链接'
      if swapon /swapfile; then
        echo '/swapfile none swap sw 0 0' >>/etc/fstab ||
          warn 'Swap 已启用，但无法写入 /etc/fstab，重启后可能失效'
      else
        unlink /swapfile || warn '无法清理 /swapfile'
        warn '无法启用 Swap，继续安装'
      fi
    else
      rm -f -- "$stage/file" || warn '无法清理 Swap 临时文件'
      warn '无法创建 Swap，继续安装'
    fi
    rmdir "$stage" || warn "无法清理 $stage"
  fi
}
render(){
  cat >"$tmp/config.yml" <<EOF
panel:
  url: "$panel"
  node_id: $node
  token_env: XNODE_TOKEN
kernel:
  type: $kernel
health_port: 0
EOF
  printf 'XNODE_TOKEN=%s\n' "$token" >"$tmp/credentials.env"
  unset token
  cat >"$tmp/xboard-node.service" <<'EOF'
[Unit]
Description=XBoard Node
After=network-online.target
Wants=network-online.target obfs-server.service

[Service]
WorkingDirectory=/etc/xboard-node
EnvironmentFile=/etc/xboard-node/credentials.env
ExecStart=/usr/local/bin/xboard-node -c /etc/xboard-node/config.yml
Restart=always
RestartSec=5
LimitNOFILE=1048576
NoNewPrivileges=true
UMask=0077

[Install]
WantedBy=multi-user.target
EOF
  cat >"$tmp/obfs-server.service" <<'EOF'
[Unit]
Description=Simple obfs HTTP
After=network-online.target xboard-node.service nginx.service
Requires=nginx.service xboard-node.service
PartOf=xboard-node.service

[Service]
ExecStart=/usr/local/bin/xnode-obfs -s 0.0.0.0 -p 8080 --obfs http -r 127.0.0.1:8388 --failover 127.0.0.1:80
DynamicUser=yes
NoNewPrivileges=true
Restart=always
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF
}
cleanup(){
  local rc=$?
  set +e
  if [[ ${rollback:-0} == 1 ]]; then
    warn "服务部署失败，正在恢复文件，备份位于 $backup"
    systemctl stop obfs-server xboard-node
    for path in "${files[@]}"; do
      if [[ -f $backup$path ]]; then cp -af "$backup$path" "$path"; else rm -f -- "$path"; fi
    done
    systemctl daemon-reload
    for svc in xboard-node obfs-server; do
      if [[ -f $backup/$svc.active ]]; then systemctl start "$svc"; fi
    done
  fi
  rm -rf -- "$tmp"
  exit "$rc"
}
backend_ready(){
  local pid
  pid=$(systemctl show -p MainPID --value xboard-node.service) || return 1
  [[ $pid =~ ^[1-9][0-9]*$ ]] || return 1
  ss -H4lntp 'sport = :8388' | awk -v pid="$pid" '
    $4=="127.0.0.1:8388" && index($0,"pid=" pid ","){ok=1}
    END{exit !ok}'
}
diagnose(){
  local logs reason
  logs=$(journalctl -u xboard-node.service --since "@$started" -n 80 -o cat --no-pager 2>/dev/null || :)
  case "${logs,,}" in
    *'server does not exist'*) reason="面板找不到节点 $node，请核对面板所属的 SS 节点 ID 或编号";;
    *203/exec*) reason='systemd 无法执行节点程序，请检查执行权限和 noexec 挂载';;
    *'invalid config'*|*'failed to load config'*) reason='节点配置加载失败';;
    *'address already in use'*) reason='端口已被占用';;
    *'no such host'*|*'temporary failure in name resolution'*) reason='面板域名解析失败';;
    *x509*|*'tls handshake'*) reason='TLS 连接异常，请检查面板证书及系统时间';;
    *'401 '*|*'403 '*|*unauthorized*|*forbidden*) reason='面板拒绝访问，请核对授权和访问策略';;
    *'404 '*) reason='面板接口或节点未找到';;
    *timeout*|*'connection refused'*) reason='连接超时或被拒绝';;
    *'initial snapshot ready'*) reason='已收到面板配置，请检查内核启动及实际监听地址';;
    *) reason='无法确定原因，请查看本次服务日志';;
  esac
  warn "$reason"
  systemctl show xboard-node.service -p ActiveState -p SubState -p ExecMainStatus -p NRestarts >&2 || :
  warn "本机查看日志（分享前请隐藏凭据）：journalctl -u xboard-node.service --since @$started -n 80 --no-pager -o cat"
}
deploy(){
  local dir=/etc/xboard-node unit=/etc/systemd/system path svc
  install -d -m700 "$dir"
  backup=$(mktemp -d /var/backups/xnode.XXXXXXXX)
  files=(/usr/local/bin/{xboard-node,xnode-obfs} "$dir"/{config.yml,credentials.env} "$unit"/{xboard-node,obfs-server}.service)
  for path in "${files[@]}"; do
    [[ ! -L $path ]] || die "请先检查符号链接 $path"
    if [[ -e $path ]]; then cp -a --parents "$path" "$backup"; fi
  done
  for svc in xboard-node obfs-server; do
    if systemctl is-active --quiet "$svc"; then touch "$backup/$svc.active"; fi
  done
  rollback=1
  for svc in obfs-server xboard-node; do
    if [[ -f $backup/$svc.active ]]; then systemctl stop "$svc"; fi
  done
  [[ -z $(ss -Hlnt 'sport = :8388 or sport = :8080') ]] || die '8080 或 8388 被占用'
  install -m755 "$tmp/xboard-node" /usr/local/bin/xboard-node
  install -m755 "$tmp/pkg/usr/bin/obfs-server" /usr/local/bin/xnode-obfs
  install -m600 "$tmp"/{config.yml,credentials.env} "$dir/"
  install -m644 "$tmp"/*.service "$unit/"
  systemctl daemon-reload
  local started i
  started=$(date +%s)
  systemctl start xboard-node obfs-server || { diagnose; die '服务启动失败'; }
  for ((i=0;i<60;i++)); do
    if backend_ready; then break; fi
    sleep 1
  done
  if ((i==60)); then
    diagnose
    die '60 秒内未确认节点进程监听 127.0.0.1:8388'
  fi
  [[ $(ss -Hlnt 'sport = :8388' | wc -l) == 1 ]] || die '8388 存在额外监听'
  systemctl is-active --quiet obfs-server
  ss -Hlntp 'sport = :8080' | grep -F '0.0.0.0:8080' >/dev/null || die '8080 监听异常'
  curl --noproxy '*' -fsSI --max-time 6 http://127.0.0.1:8080/ >/dev/null
  systemctl enable xboard-node obfs-server
  rollback=0
  echo "安装完成，节点 $node，内核 $kernel，入口 TCP 8080，备份 $backup"
}
main(){
  local only=0
  if [[ $# == 1 && $1 == --tune-only ]]; then only=1; else parse "$@"; fi
  source /etc/os-release
  supported "$ID" "$VERSION_ID" || die '不支持此发行版'
  [[ $EUID == 0 && $(uname -m) == x86_64 && -d /run/systemd/system ]] || die '需要 root、AMD64 和 systemd'
  exec 9>/run/xnode-install.lock
  flock -n 9 || die '已有安装任务'
  rollback=0
  tmp=$(mktemp -d)
  trap cleanup EXIT
  trap 'exit 130' INT TERM
  if ((only)); then tune; return; fi
  render
  deps
  fetch https://raw.githubusercontent.com/ishagua/xnode/v1.0.0/releases/v1.0.0/xnode.tar.gz "$tmp/archive" c3001858d1807feb2a785edae2378d3f35fbd6ccb01b1a8a4d1e26af35108496
  tar -xOzf "$tmp/archive" xboard-node >"$tmp/xboard-node"
  nginx -t
  systemctl enable --now nginx
  curl --noproxy '*' -fsSI --max-time 5 http://127.0.0.1/ >/dev/null
  clock_setup
  tune
  swap_setup
  mkdir -p /var/backups
  deploy
}
main "$@"
