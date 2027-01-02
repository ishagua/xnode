# XNode

[最新版 v1.0.3](https://github.com/ishagua/xnode/releases/tag/v1.0.3) · [安装脚本](https://github.com/ishagua/xnode/blob/v1.0.3/install.sh) · [节点程序、校验值和源码](releases/v1.0.0/)

在一台 VPS 上部署一个 XBoard **Shadowsocks（SS）** 节点。默认使用 Xray，可选 Sing-box。v1.0.3 更新了安装脚本，继续使用 v1.0.0 的节点程序。

| 使用场景 | 操作 |
|---|---|
| 新服务器 | [安装节点](#安装节点) |
| 已有节点，只需处理重复参数或关闭 TCP Fast Open | [仅更新内核参数](#仅更新内核参数) |
| 已完成去重且 Fast Open 为 0 | 无需重装，重启后[检查状态](#检查状态) |

## 安装节点

支持 AMD64 的 Ubuntu 20.04、22.04、24.04 和 Debian 12、13。需要 root、Bash、systemd、curl 和可用的软件源。Ubuntu 需要启用 Universe。20.04 已结束标准支持，建议选用仍有安全更新的版本。

1. 在 XBoard 后台确认节点协议为 **Shadowsocks**，记录该面板的节点 ID 和通信密钥。VLESS 节点不适用。
2. 设置客户端使用 TCP 8080 和 HTTP simple-obfs。确保 8080、8388 可用，Nginx 可在 80 端口提供正常 HTTP 响应。脚本不改防火墙或云安全组。
3. 将下方示例域名和密钥替换为自己的值，在 root 终端执行。脚本只会询问节点 ID。

```bash
curl -fsSL https://raw.githubusercontent.com/ishagua/xnode/v1.0.3/install.sh | bash -s -- --panel https://panel.example.org --token 'YOUR_TOKEN'
```

**完整安装会替换已有单节点配置并重启服务。** 请勿在多实例主机上运行。明文密钥可能保留在命令历史中。也可以先用 Bash 隐藏读取密钥，参数仍可能在进程列表中短暂可见。

```bash
read -rsp '通信密钥：' TOKEN && echo
curl -fsSL https://raw.githubusercontent.com/ishagua/xnode/v1.0.3/install.sh | bash -s -- --panel https://panel.example.org --token "$TOKEN" --kernel singbox --node-id 3
unset TOKEN
```

| 参数 | 用法 |
|---|---|
| `--panel` | 安装必填，面板 HTTPS 地址 |
| `--token` | 安装必填，面板通信密钥 |
| `--node-id` | 正整数，提供后无需交互，省略时从终端读取 |
| `--kernel` | 默认 `xray`，可选 `singbox` |
| `--tune-only` | 单独使用，只调整内核参数 |

## 仅更新内核参数

已安装 v1.0.0 或 v1.0.1 的节点可直接执行。无需面板、密钥或节点 ID，不替换程序，不重启节点。

```bash
curl -fsSL https://raw.githubusercontent.com/ishagua/xnode/v1.0.3/install.sh | bash -s -- --tune-only
```

- 脚本检查已有 sysctl 配置，关闭 TCP Fast Open，启用 SYN Cookies 和 MTU 探测，在内核支持时启用 BBR 和 fq。
- 对 `/etc/sysctl.d/99-nokvm-base.conf` 中独立的 `net.ipv4.tcp_fastopen = 3`，先备份再改为 0。若已有配置覆盖所需参数，脚本会备份并移除冗余的 `99-zz-xnode.conf`。备份位于原目录，后缀为 `.bak.随机字符`。
- 仅自动迁移匹配旧版文件指纹的 `99-custom.conf`。其他配置可能在重载时覆盖当前值。服务商重写配置或系统重启后，请再次检查。

## 检查状态

```bash
sysctl net.ipv4.tcp_fastopen net.ipv4.tcp_congestion_control net.core.default_qdisc
systemctl is-active xboard-node obfs-server nginx
ss -lntp 'sport = :80 or sport = :8080 or sport = :8388'
curl --noproxy '*' -fsSI --max-time 6 http://127.0.0.1:8080/
```

Fast Open 应为 `0`。三个服务应分别返回 `active`。HTTP 测试只验证回落，实际连接还需用客户端验证。

| TCP 监听 | 用途 |
|---|---|
| `0.0.0.0:8080` | simple-obfs 公网入口，仅转发 TCP |
| `127.0.0.1:8388` | SS 本地后端，无需公网放行 |
| `80` | Nginx 网站及 HTTP 回落，已有站点配置会保留 |

## 管理与排错

```bash
systemctl restart xboard-node
systemctl status xboard-node obfs-server nginx --no-pager
journalctl -u xboard-node -u obfs-server -n 60 --no-pager -o cat
```

| 现象 | 检查方法 |
|---|---|
| `Server does not exist` | 确认节点属于当前面板、ID 正确，且后台协议为 Shadowsocks |
| 60 秒内未确认 8388 监听 | 查看回滚前日志中的首条错误，检查面板响应、证书、内核启动和端口占用 |
| HTTP 回落失败 | 先检查 `nginx -t` 和 `curl -I http://127.0.0.1/`，再查看 obfs-server 日志 |
| 重启后 Fast Open 又开启 | 检查服务商是否重新生成了 sysctl 文件，核对后重新执行 `--tune-only` |

配置和凭据保存在 `/etc/xboard-node/`，文件权限为 0600。服务部署失败时脚本尝试恢复节点文件和运行状态。软件包、时区、内核参数、Swap 和 Nginx 的变动会保留。备份目录 `/var/backups/xnode.*` 含凭据，分享日志前请隐藏密钥和请求 URL。

完整安装设置香港时区和时间同步。内存不足 2 GiB、无 Swap、根分区为 ext 系或 XFS 且可用空间超过 2 GiB 时，尝试创建 1 GiB Swap。创建、启用或写入开机配置失败时会提示并继续安装。安装器校验并提取 Debian simple-obfs 0.0.5-6 的服务端程序，该文件不会随 apt 自动更新。官方节点升级可能覆盖定制程序。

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
