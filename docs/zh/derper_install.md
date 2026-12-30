# derper_install.sh 使用说明

## 脚本简介
这是一个用于自动化部署与运维 Tailscale 自建 DERP 中继服务器与 STUN UDP 打洞服务器的脚本：
1. **符合 Apple 安全规范（365天有效期 + SAN + ServerAuth）**：
   - 自动生成符合 iOS 13+ / macOS 10.15+「证书有效期不得超过 398 天」安全策略的自签名 TLS 证书；
   - 自动注入 `subjectAltName` (SAN) 与 `extendedKeyUsage = serverAuth` (ServerAuthEKU)，彻底杜绝 Apple 设备及 Shadowrocket 报 `Trust evaluate failure` 错误。
2. **原生 STUN UDP 打洞支持（解决 UDP: false 问题）**：
   - 默认开启 STUN 端口（默认 3478 UDP），并在防火墙中自动放行对应端口；
   - 让 Tailscale 客户端执行 `tailscale netcheck` 时能够正常获取公网映射地址，恢复两端设备间的 P2P UDP 直连打洞能力。
3. **服务守护与管理**：
   - 自动注册 `/etc/init.d/derper` 系统服务，并在 systemd 环境下自动执行 `systemctl daemon-reload` 刷新服务列表，支持一键启停、状态监控与实时日志查看。
4. **一键重新生成合规证书 & 自动输出 Tailscale `derpMap` 配置**：
   - 提供 `gencert` 命令，支持已有老节点一键无损重签 365 天合规新证书并热加载；
   - 部署完成后自动输出可直接复制到 Tailscale 后台 Access Controls 的 `derpMap` 配置片段，也可随时执行 `derpmap` 子命令查看。

---

## 常用命令示例

### 1. 默认快速安装与部署
```bash
sudo ./scripts/derper_install.sh
# 或通过 Makefile:
make install-derper
```

### 2. 自定义参数安装（域名、TCP端口、STUN UDP端口）
```bash
# 格式: sudo ./scripts/derper_install.sh [域名] [DERP端口] [STUN端口]
sudo ./scripts/derper_install.sh rmlb1495562.bohrium.tech 50003 3478
```

### 3. 一键重新生成 365 天 Apple 合规自签名证书并重启
适用于证书过期或老版本 10 年证书需更换为 365 天合规证书的场景：
```bash
sudo ./scripts/derper_install.sh gencert rmlb1495562.bohrium.tech
# 或通过 Makefile:
make derper-gencert
```

### 4. 服务状态与日志查看
```bash
# 查看服务状态
service derper status

# 查看实时运行日志
service derper logs
# 或:
tail -f /root/derp/derper.log

# 重启服务
service derper restart
```

### 5. 查看 Tailscale 后台 `derpMap` 配置
```bash
# 输出当前已部署节点的 derpMap 配置（可直接粘贴到 Tailscale Access Controls）
./scripts/derper_install.sh derpmap

# 或指定域名/端口/STUN端口生成
REGION_ID=901 ./scripts/derper_install.sh derpmap derp.example.com 50003 3478
```

### 6. 卸载 DERP 服务
```bash
sudo ./scripts/derper_install.sh uninstall
# 或通过 Makefile:
make uninstall-derper
```
