# ts_routes.sh / ts-routes.bat 使用说明

## 脚本简介
用于管理 Windows 主机上 Tailscale 的子网路由通告（`--advertise-routes`），支持在 **Git Bash / WSL** 中使用 `ts_routes.sh`，或在 **Windows CMD / 双击运行** `ts-routes.bat`（自动请求管理员权限）。

## 核心功能
- **查看通告列表**：实时读取 `tailscale debug prefs` 中当前已通告的子网路由（自动过滤 `0.0.0.0/0` 与 `::/0`）。
- **扫描 VPN 网段 (`S`)**：自动扫描本机非物理/非虚拟化/非代理网卡上的私有网段路由，支持按序号或 `all` 一键批量通告。
- **检查 IP 路由 (`C`)**：查询目标 IP 实际命中的网卡、网段与下一跳，自动识别是否被代理 TUN 接管或仅命中默认路由，并可一键加入通告列表。
- **手动添加 (`A`)**：支持以逗号或空格分隔输入多个网段或单个 IP（未带掩码自动补全 `/32`）。
- **按序号删除 (`D`)**：按列表序号快速移除不再需要的通告网段。

## 使用示例

### 1. Git Bash / WSL 环境
```bash
./scripts/tools/ts_routes.sh
```

### 2. Windows 原生环境
直接双击运行或在命令提示符中执行 `scripts/tools/ts-routes.bat`（脚本会自动提权执行内置 PowerShell 逻辑）。

> **提示**：新增通告网段后，请在 Tailscale 管理后台（Admin Console）手动批准对应子网路由。
