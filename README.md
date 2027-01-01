# XNode

单节点 Shadowsocks 部署，支持 Ubuntu 20.04、22.04、24.04 及 Debian 12、13 的 AMD64 systemd 主机。推荐空白 VPS，需 root、curl、有效的软件源和证书。Ubuntu 需启用 Universe。20.04 已结束标准支持，请使用仍有安全更新的系统。

## 安装

在 root 的 Bash 中执行。先读取密钥可避免把明文写入命令历史。参数仍可能在进程列表中短暂可见。

```bash
read -rsp 'Token: ' TOKEN && echo
curl -fsSL https://raw.githubusercontent.com/ishagua/xnode/main/install.sh | bash -s -- --panel https://panel.example.org --token "$TOKEN"
unset TOKEN
```

面板地址须为 HTTPS。替换为自己的域名，脚本只会询问节点 ID。追加 `--node-id 3` 可无人值守，追加 `--kernel singbox` 切换内核，默认 xray。仅适用于单个 SS 节点。重新执行会替换本机单节点配置，勿用于多实例主机。

## 服务与网络

- 在面板中设置对外 TCP 端口 8080 和 HTTP simple-obfs。两个内核的 SS 后端均绑定 127.0.0.1:8388。此入口只转发 TCP。
- Nginx 默认站点使用 80，需对本机 HTTP HEAD 返回成功。安装器不修改现有站点、安全组或防火墙。需要公网访问时请确认安全组和防火墙放行 80、8080。不要开放 8388。
- 使用固定 SHA256 的 Debian simple-obfs 0.0.5-6 包，仅提取 obfs-server，避免安装第二个 SS 服务。此旧组件不会随 apt 自动更新。
- 配置和凭据位于 /etc/xboard-node，权限 0600。备份在 /var/backups/xnode.*，含凭据。命令行参数和日志可能含敏感信息，请勿公开。请勿用官方升级覆盖定制程序。
- 服务部署失败时恢复此前的节点文件和运行状态。软件包、时区、内核配置、Swap 及 Nginx 的改动会保留。
- 时区 Asia/Hong_Kong，复用 NTP 或开启系统同步。内存不足 2 GiB、无 Swap、磁盘剩余超过 2 GiB 且根分区为 ext 系或 XFS 时尝试创建 1 GiB Swap。
- 全局关闭 TCP Fast Open。按支持情况启用 BBR 和 fq。配置在 /etc/sysctl.d/99-zz-xnode.conf。仅自动迁移匹配旧版指纹的 99-custom.conf。旧 limits.conf 不改动。重启后可用 sysctl net.ipv4.tcp_fastopen 确认结果为 0。

```bash
systemctl status xboard-node obfs-server nginx
systemctl restart xboard-node
journalctl -u xboard-node -u obfs-server -n 50 --no-pager
ss -lntp
```

## 对应源码和构建

基于 [cedar2025/xboard-node](https://github.com/cedar2025/xboard-node/tree/0a29338e1f102a462363ce3527417029f89bab28)，上游与改动适用 [MPL-2.0](MPL-2.0.txt)。loopback.patch 限定两个内核的 SS 入站地址及端口。发布包使用重新编译的版本。使用 Go 1.26.2 在 Linux AMD64 构建。

```bash
git clone https://github.com/cedar2025/xboard-node.git source
git -C source checkout 0a29338e1f102a462363ce3527417029f89bab28
git -C source apply ../loopback.patch
(cd source && CGO_ENABLED=0 go build -ldflags '-s -w -X main.version=v1.0.0-xnode' -tags 'with_quic with_utls with_wireguard with_acme with_clash_api' -o xboard-node ./cmd/xboard-node)
bash tests/check.sh source/xboard-node
bash tests/rollback.sh
```

测试需要 Python 3 和 ss。模拟面板在本地 19091 端口使用虚拟密钥，测试时请确保 8388、18080、19091 空闲。回滚测试使用临时目录和模拟服务。

## 仅更新 sysctl 配置

已有节点可用 root 执行下列命令，无需提供面板、ID 或密钥，不重启节点。

```bash
curl -fsSL https://raw.githubusercontent.com/ishagua/xnode/v1.0.2/install.sh | bash -s -- --tune-only
```

扫描 sysctl.d 和 /etc/sysctl.conf 已有设置，按需补充。对 /etc/sysctl.d/99-nokvm-base.conf 中独立的 tcp_fastopen = 3 先备份再改为 0。若 XNode 配置完全重复，备份后移除。备份位于原目录，后缀为 .bak.随机字符。服务商重写文件后需重新核对。其他自定义文件中的冲突项可能仍会在系统重载时覆盖设置，请在重启后用 sysctl net.ipv4.tcp_fastopen 验证。
