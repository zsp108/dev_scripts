#!/usr/bin/env bash
# ==============================================================================
# 脚本名称: ts_routes.sh
# 描述:     Windows Tailscale 子网路由管理工具 (支持 Git Bash / WSL)
# 特性:
#   1. 查看当前 Tailscale 已通告的子网路由列表
#   2. 自动扫描本机 VPN 网卡路由中的内网网段并批量添加
#   3. 检查指定 IP 的实际路由归属，识别代理 TUN 接管与默认路由
#   4. 支持手动添加网段/IP 及按序号删除已通告网段
# ==============================================================================

export MSYS_NO_PATHCONV=1

# ----------------- 颜色定义 -----------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'
# -------------------------------------------

TS=""
CUR_ROUTES=()

# PowerShell 扫描脚本：从 VPN 网卡路由中筛选内网网段
SCAN_PS_SCRIPT=$(cat <<'PS'
function Test-Contains($prefix, $ip) {
    $net, $len = $prefix -split '/'
    $a = [Net.IPAddress]::Parse($net).GetAddressBytes()
    $b = [Net.IPAddress]::Parse($ip).GetAddressBytes()
    for ($i = 0; $i -lt [int]$len; $i++) {
        $k = [int][math]::Floor($i / 8); $bit = 128 -shr ($i % 8)
        if (($a[$k] -band $bit) -ne ($b[$k] -band $bit)) { return $false }
    }
    return $true
}
$skipName = 'Tailscale|VMware|VirtualBox|Hyper-V|vEthernet|WSL|sing|Loopback|Bluetooth'
$phys = @(Get-NetAdapter -Physical | ForEach-Object { $_.ifIndex })
$skip = $phys + @(Get-NetAdapter -IncludeHidden |
    Where-Object { "$($_.Name) $($_.InterfaceDescription)" -match $skipName } | ForEach-Object { $_.ifIndex })
$ips = @(Get-NetIPAddress -AddressFamily IPv4)
$own = @($ips | ForEach-Object { "$($_.IPAddress)/32" })
$lan = @($ips | Where-Object { $phys -contains $_.InterfaceIndex -and $_.IPAddress -notlike '169.254.*' } |
    ForEach-Object { $_.IPAddress })
Get-NetRoute -AddressFamily IPv4 | Where-Object {
    $p = $_.DestinationPrefix
    $skip -notcontains $_.InterfaceIndex -and $_.InterfaceAlias -notmatch $skipName -and
    $p -match '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)' -and
    $p -notmatch '\.255/32$' -and $own -notcontains $p -and
    -not ($lan | Where-Object { Test-Contains $p $_ })
} | Sort-Object DestinationPrefix -Unique | ForEach-Object { "$($_.DestinationPrefix)|$($_.InterfaceAlias)" }
PS
)

# --- 1. 基础辅助函数 ---

# 查找 tailscale.exe 路径
find_tailscale() {
    local candidate
    for candidate in \
        "/c/Program Files/Tailscale/tailscale.exe" \
        "/mnt/c/Program Files/Tailscale/tailscale.exe"; do
        if [ -f "$candidate" ]; then
            TS="$candidate"
            return 0
        fi
    done

    echo -e "${RED}错误: 找不到 tailscale.exe，请确认已安装 Windows 版 Tailscale。${NC}"
    exit 1
}

# 执行一段 PowerShell（Base64 UTF-16LE 编码传递，避免引号与中文乱码问题）
ps_run() {
    local script="$1"
    local head='$ProgressPreference="SilentlyContinue"; [Console]::OutputEncoding=[Text.Encoding]::UTF8; '
    local encoded
    encoded=$(printf '%s%s' "$head" "$script" | iconv -f UTF-8 -t UTF-16LE | base64 | tr -d '\n')
    powershell.exe -NoProfile -EncodedCommand "$encoded" 2>/dev/null | tr -d '\r'
}

# 获取当前通告的子网路由列表（排除默认路由 0.0.0.0/0 和 ::/0）
current_routes() {
    "$TS" debug prefs >/dev/null 2>&1 || return 1
    ps_run '$j = & "C:\Program Files\Tailscale\tailscale.exe" debug prefs | Out-String | ConvertFrom-Json
        @($j.AdvertiseRoutes) | Where-Object { $_ -and $_ -ne "0.0.0.0/0" -and $_ -ne "::/0" }'
}

# 应用完整的通告网段列表
apply_routes() {
    local joined
    joined=$(printf '%s\n' "$@" | grep -v '^$' | sort -u | paste -sd, -)
    if "$TS" set "--advertise-routes=$joined"; then
        echo -e "${GREEN}设置成功。新增网段请到管理后台批准。${NC}"
    else
        echo -e "${RED}设置失败（可尝试以管理员身份运行终端）。${NC}"
    fi
}

# 判断元素是否已在 CUR_ROUTES 中
route_exists() {
    local target="$1"
    local item
    for item in "${CUR_ROUTES[@]}"; do
        [ "$item" = "$target" ] && return 0
    done
    return 1
}

# 加载当前通告路由到全局数组 CUR_ROUTES
load_current_routes() {
    local out line
    out=$(current_routes) || {
        echo -e "${RED}错误: 读取失败，请确认 Tailscale 已运行。${NC}"
        exit 1
    }

    CUR_ROUTES=()
    if [ -n "$out" ]; then
        while IFS= read -r line; do
            [ -n "$line" ] && CUR_ROUTES+=("$line")
        done <<< "$out"
    fi
}

# 打印标题与当前通告列表
print_menu() {
    local i
    echo
    echo -e "${CYAN}===============================================${NC}"
    echo -e "${GREEN}             当前通告的网段${NC}"
    echo -e "${CYAN}===============================================${NC}"
    if [ ${#CUR_ROUTES[@]} -eq 0 ]; then
        echo "  （无）"
    else
        for i in "${!CUR_ROUTES[@]}"; do
            echo "  $((i + 1)). ${CUR_ROUTES[i]}"
        done
    fi
    echo
    echo -e "${YELLOW}[S] 扫描VPN网段  [A] 手动添加  [C] 检查IP  [D] 删除  [Q] 退出${NC}"
}

# --- 2. 交互功能模块 ---

# [C] 检查指定 IP 的实际路由
handle_check_ip() {
    local ip res alias prefix hop alias_lower yes
    read -rp "要检查的 IP（回车取消）: " ip
    [ -n "$ip" ] || return 0

    if ! [[ $ip =~ ^((25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])\.){3}(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])$ ]]; then
        echo -e "${RED}IP 格式不对${NC}"
        return 0
    fi

    res=$(ps_run "Find-NetRoute -RemoteIPAddress '$ip' -ErrorAction SilentlyContinue | Where-Object { \$_.DestinationPrefix } | Select-Object -First 1 | ForEach-Object { \$_.InterfaceAlias + '|' + \$_.DestinationPrefix + '|' + \$_.NextHop }")
    if [ -z "$res" ]; then
        echo -e "${RED}没有到该 IP 的路由${NC}"
        return 0
    fi

    IFS='|' read -r alias prefix hop <<< "$res"
    printf '  网卡: %s\n  匹配网段: %s\n  下一跳: %s\n' "$alias" "$prefix" "$hop"

    alias_lower=$(printf '%s' "$alias" | tr '[:upper:]' '[:lower:]')
    if [[ $alias_lower =~ sing|clash|meta|wintun ]]; then
        echo -e "${YELLOW}  被代理的 TUN 接管了。请在代理里排除该网段，或先退出代理再检查。${NC}"
    elif (( ${prefix#*/} <= 1 )); then
        echo -e "${YELLOW}  只匹配到默认路由，没有专门的路由。请检查 VPN 或虚拟机网络。${NC}"
    elif route_exists "$prefix"; then
        echo -e "${GREEN}  该网段已在通告列表中。${NC}"
    else
        read -rp "  添加 $prefix 到通告列表？(y/N) " yes
        case "$yes" in
            y|Y) apply_routes "${CUR_ROUTES[@]}" "$prefix" ;;
        esac
    fi
}

# [A] 手动添加网段或 IP
handle_add_routes() {
    local text r
    local add=()
    read -rp "网段或 IP（逗号/空格分隔，回车取消）: " text
    [ -n "$text" ] || return 0

    text=$(printf '%s' "$text" | tr ',，' ' ')
    for r in $text; do
        [[ $r == */* ]] || r="$r/32"
        add+=("$r")
    done

    if [ ${#add[@]} -gt 0 ]; then
        apply_routes "${CUR_ROUTES[@]}" "${add[@]}"
    fi
}

# [D] 按序号删除已通告网段
handle_delete_route() {
    local n
    local remaining=()
    local i
    read -rp "要删除的序号（回车取消）: " n
    [ -n "$n" ] || return 0

    if [[ $n =~ ^[1-9][0-9]*$ ]] && (( n <= ${#CUR_ROUTES[@]} )); then
        for i in "${!CUR_ROUTES[@]}"; do
            if (( i != n - 1 )); then
                remaining+=("${CUR_ROUTES[i]}")
            fi
        done
        apply_routes "${remaining[@]}"
    else
        echo -e "${RED}序号无效${NC}"
    fi
}

# [S] 扫描本机 VPN 网卡路由中的新内网网段
handle_scan_routes() {
    local prefix alias text n
    local found=()
    local pick=()

    while IFS='|' read -r prefix alias; do
        [ -n "$prefix" ] || continue
        route_exists "$prefix" && continue
        found+=("$prefix")
        printf '  %d. %-20s [%s]\n' "${#found[@]}" "$prefix" "$alias"
    done <<< "$(ps_run "$SCAN_PS_SCRIPT")"

    if [ ${#found[@]} -eq 0 ]; then
        echo -e "${YELLOW}没有发现新网段（确认 VPN 已连接，全局模式需手动添加）。${NC}"
        return 0
    fi

    read -rp "序号（逗号分隔），all 为全部，回车取消: " text
    [ -n "$text" ] || return 0

    if [ "$(printf '%s' "$text" | tr '[:upper:]' '[:lower:]')" = "all" ]; then
        pick=("${found[@]}")
    else
        text=$(printf '%s' "$text" | tr ',，' ' ')
        for n in $text; do
            if [[ $n =~ ^[1-9][0-9]*$ ]] && (( n <= ${#found[@]} )); then
                pick+=("${found[n - 1]}")
            fi
        done
    fi

    if [ ${#pick[@]} -gt 0 ]; then
        apply_routes "${CUR_ROUTES[@]}" "${pick[@]}"
    fi
}

# --- 3. 主控入口 ---

main() {
    find_tailscale

    local op
    while true; do
        load_current_routes
        print_menu
        read -rp "请选择: " op || break

        case "$op" in
            q|Q) break ;;
            c|C) handle_check_ip ;;
            a|A) handle_add_routes ;;
            d|D) handle_delete_route ;;
            s|S) handle_scan_routes ;;
            "")  continue ;;
            *)   echo -e "${YELLOW}无效选项: $op${NC}" ;;
        esac
    done
}

main "$@"
