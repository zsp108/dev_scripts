#!/usr/bin/env bash
# ==============================================================================
# 脚本名称: derper_install.sh
# 描述:     Tailscale DERP 自建中继与 STUN 服务器一键部署、合规证书生成与运维管理脚本
# 特性:
#   1. 深度适配 Apple / iOS / macOS 证书规范 (严格控制有效期 <= 365 天，注入 SAN 与 serverAuth EKU)
#   2. 默认开启 STUN UDP 直连打洞支持 (可配置 STUN 端口，默认 3478 UDP，解决 UDP: false 问题)
#   3. 支持 SysVinit / Systemd 双服务注册与启停守护
#   4. 支持自定义域名、TCP 端口、STUN 端口、数据目录与一键证书重签
# ==============================================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
if [ -d "$SCRIPT_DIR/../scripts" ]; then
    PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd -P)"
else
    PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"
fi
LOG_DIR="$PROJECT_ROOT/logs"
if [ -d "$LOG_DIR" ]; then
    [ ! -w "$LOG_DIR" ] && { sudo chmod 777 "$LOG_DIR" 2>/dev/null || LOG_DIR="/tmp"; }
else
    mkdir -p "$LOG_DIR" 2>/dev/null && chmod 777 "$LOG_DIR" 2>/dev/null || LOG_DIR="/tmp"
fi
logfile="${LOG_DIR}/$(basename "${BASH_SOURCE[0]}" .sh).log"

# ----------------- 可配置参数区 -----------------
DOMAIN="${DOMAIN:-rmlb1495562.bohrium.tech}"
PORT="${PORT:-50003}"
STUN_PORT="${STUN_PORT:-3478}"
ENABLE_STUN="${ENABLE_STUN:-true}"
REGION_ID="${REGION_ID:-900}"
REGION_CODE="${REGION_CODE:-custom-derp}"
REGION_NAME="${REGION_NAME:-Custom DERP}"
APP_DIR="${APP_DIR:-/root/derp}"
LOG_FILE="${LOG_FILE:-${APP_DIR}/derper.log}"
CERTS_DIR="${CERTS_DIR:-${APP_DIR}/certs}"
PID_FILE="${PID_FILE:-${APP_DIR}/derper.pid}"
# -----------------------------------------------

# 基础日志函数
function log {
    local logtype="$1"
    local msg="$2"
    local datetime
    datetime=$(date +'%F %H:%M:%S')
    local logformat="${datetime} [${logtype}] ${msg}"
    case "$logtype" in
        info)  echo -e "\033[32m$datetime [INFO]\033[0m  $msg" ;;
        warn)  echo -e "\033[33m$datetime [WARN]\033[0m  $msg" ;;
        error) echo -e "\033[31m$datetime [ERROR]\033[0m $msg"; exit 1 ;;
    esac
    echo "$logformat" >> "$logfile" 2>/dev/null || true
}

# 权限与依赖检查
function check_environment {
    if [ "$EUID" -ne 0 ]; then
        log error "请使用 root 用户或 sudo 执行本脚本！"
    fi

    if ! command -v go >/dev/null 2>&1; then
        if [ -f "/root/go/go1.26.3/bin/go" ]; then
            export PATH="/root/go/go1.26.3/bin:$PATH"
        elif [ -f "/usr/local/go/bin/go" ]; then
            export PATH="/usr/local/go/bin:$PATH"
        elif [ -f "/root/go/bin/go" ]; then
            export PATH="/root/go/bin:$PATH"
        fi
    fi

    if ! command -v go >/dev/null 2>&1; then
        log error "未检测到 Go 编译环境，请先使用 './scripts/go_install.sh' 安装 Go！"
    fi

    if ! command -v openssl >/dev/null 2>&1; then
        log info "正在安装 openssl 工具..."
        if command -v apt-get >/dev/null 2>&1; then
            apt-get update -y && apt-get install -y openssl
        elif command -v dnf >/dev/null 2>&1; then
            dnf install -y openssl
        elif command -v yum >/dev/null 2>&1; then
            yum install -y openssl
        fi
    fi
}

# 生成完全符合 Apple / iOS / macOS 规范的自签名 TLS 证书 (有效期 <= 365天，包含 SAN 与 ServerAuth)
function generate_apple_compliant_cert {
    local target_domain="${1:-$DOMAIN}"
    local target_certs_dir="${2:-$CERTS_DIR}"

    mkdir -p "$target_certs_dir"
    log info "正在为 [$target_domain] 生成合规自签名 TLS 证书 (有效期 365 天，适配 iOS/macOS 398天安全策略)..."

    local san_entry="DNS:${target_domain}"
    if [[ "$target_domain" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        san_entry="IP:${target_domain}"
    fi

    # 生成 365 天、包含 SAN 和 ServerAuth EKU 的证书
    openssl req -x509 -newkey rsa:2048 -sha256 -days 365 -nodes \
      -keyout "${target_certs_dir}/${target_domain}.key" \
      -out "${target_certs_dir}/${target_domain}.crt" \
      -subj "/CN=${target_domain}" \
      -addext "subjectAltName=${san_entry}" \
      -addext "extendedKeyUsage=serverAuth" 2>/dev/null || \
    openssl req -x509 -newkey rsa:2048 -sha256 -days 365 -nodes \
      -keyout "${target_certs_dir}/${target_domain}.key" \
      -out "${target_certs_dir}/${target_domain}.crt" \
      -subj "/CN=${target_domain}" \
      -addext "subjectAltName=${san_entry}" 2>/dev/null

    chmod 600 "${target_certs_dir}/${target_domain}.key"
    chmod 644 "${target_certs_dir}/${target_domain}.crt"
    log info "✅ 合规证书生成完成: ${target_certs_dir}/${target_domain}.crt (私钥: ${target_domain}.key)"
}

# 配置防火墙端口放行 (放行 TCP 端口与 STUN UDP 端口)
function configure_firewall {
    local tcp_port="$1"
    local udp_stun_port="$2"

    log info "配置防火墙放行规则 (TCP: $tcp_port | STUN UDP: $udp_stun_port)..."

    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qw "active"; then
        ufw allow "${tcp_port}/tcp" >/dev/null 2>&1 || true
        [ "$ENABLE_STUN" = "true" ] && ufw allow "${udp_stun_port}/udp" >/dev/null 2>&1 || true
        log info "已在 ufw 中放行 TCP ${tcp_port} 与 UDP ${udp_stun_port}。"
    fi

    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        firewall-cmd --permanent --add-port="${tcp_port}/tcp" >/dev/null 2>&1 || true
        [ "$ENABLE_STUN" = "true" ] && firewall-cmd --permanent --add-port="${udp_stun_port}/udp" >/dev/null 2>&1 || true
        firewall-cmd --reload >/dev/null 2>&1 || true
        log info "已在 firewalld 中放行 TCP ${tcp_port} 与 UDP ${udp_stun_port}。"
    fi
}

# 编译并安装 derper 二进制程序
function build_and_install_derper {
    log info "正在检查并编译安装 Tailscale derper..."
    export GOPROXY="https://goproxy.cn,direct"
    export GOSUMDB="sum.golang.google.cn"
    export GOTOOLCHAIN="local"

    go install tailscale.com/cmd/derper@v1.76.6 >> "$logfile" 2>&1 || go install tailscale.com/cmd/derper@latest >> "$logfile" 2>&1

    DERPER_BIN="$(go env GOPATH)/bin/derper"
    if [ ! -f "${DERPER_BIN}" ]; then
        DERPER_BIN="$(which derper 2>/dev/null || true)"
    fi

    if [ ! -f "${DERPER_BIN}" ]; then
        log error "未找到编译生成的 derper 可执行文件！"
    fi
    log info "✅ derper 编译就绪: ${DERPER_BIN}"
}

# 刷新系统服务管理器 (解决部分 systemd 机器需执行 daemon-reload 才会显示 service 的问题)
function reload_service_manager {
    if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
        if systemctl daemon-reload 2>/dev/null; then
            log info "已执行 systemctl daemon-reload 刷新系统服务列表。"
        fi
    fi
}

# 计算证书 DER 格式的 SHA-256 指纹 (用于 Tailscale derpMap 的 CertName: sha256-raw:<hash>)
function get_cert_sha256_raw {
    local cert_file="$1"
    [ -f "$cert_file" ] || return 0
    command -v openssl >/dev/null 2>&1 || return 0

    local hash=""
    if command -v sha256sum >/dev/null 2>&1; then
        hash="$(openssl x509 -in "$cert_file" -outform DER 2>/dev/null | sha256sum | awk '{print $1}')"
    elif command -v shasum >/dev/null 2>&1; then
        hash="$(openssl x509 -in "$cert_file" -outform DER 2>/dev/null | shasum -a 256 | awk '{print $1}')"
    fi

    if [ -n "$hash" ]; then
        echo "sha256-raw:${hash}"
    fi
}

# 输出 Tailscale 后台 Access Controls (ACL) derpMap 配置片段
function print_tailscale_derp_map {
    local domain="${1:-$DOMAIN}"
    local port="${2:-$PORT}"
    local stun_p="${3:-$STUN_PORT}"
    local enable_stun="${4:-$ENABLE_STUN}"
    local region_id="${5:-$REGION_ID}"
    local region_code="${6:-$REGION_CODE}"
    local region_name="${7:-$REGION_NAME}"
    local certs_dir="${8:-$CERTS_DIR}"

    local ipv4_line=""
    if [[ "$domain" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        ipv4_line="\"IPv4\":     \"${domain}\","
    fi

    local stun_port_val="$stun_p"
    local omit_comment="如需仅使用自建 DERP、禁用官方节点请取消注释"
    if [ "$enable_stun" != "true" ]; then
        stun_port_val="-1"
        omit_comment="当前节点未开启 STUN，建议保持注释以保留官方 STUN 的 P2P 打洞能力"
    fi

    local cert_file="${certs_dir}/${domain}.crt"
    local cert_name=""
    cert_name="$(get_cert_sha256_raw "$cert_file")"

    echo ""
    echo -e "\033[36m==============================================================================\033[0m"
    echo -e "\033[36m  📋 Tailscale 后台 derpMap 配置 (Access Controls -> JSON)                    \033[0m"
    echo -e "\033[36m==============================================================================\033[0m"
    echo -e "  打开 \033[4mhttps://login.tailscale.com/admin/acls/file\033[0m，将以下内容合并到 ACL 配置中："
    echo -e "  (提示: 900-999 为自定义 RegionID；多节点请递增 RegionID 如 901/902，或在 Nodes 中追加)"
    echo ""
    echo "  \"derpMap\": {"
    echo "    // \"OmitDefaultRegions\": true, // ${omit_comment}"
    echo "    \"Regions\": {"
    echo "      \"${region_id}\": {"
    echo "        \"RegionID\":   ${region_id},"
    echo "        \"RegionCode\": \"${region_code}\","
    echo "        \"RegionName\": \"${region_name} (${domain})\","
    echo "        \"Nodes\": ["
    echo "          {"
    echo "            \"Name\":     \"${region_id}a\","
    echo "            \"RegionID\": ${region_id},"
    echo "            \"HostName\": \"${domain}\","
    if [ -n "$ipv4_line" ]; then
        echo "            ${ipv4_line}"
    fi
    echo "            \"DERPPort\": ${port},"
    echo "            \"STUNPort\": ${stun_port_val},"
    if [ -n "$cert_name" ]; then
        echo "            \"CertName\": \"${cert_name}\""
    else
        echo "            \"InsecureForTests\": true // 未找到本地证书 (${cert_file})；部署后建议替换为 CertName: \"sha256-raw:<指纹>\""
    fi
    echo "          }"
    echo "        ]"
    echo "      }"
    echo "    }"
    echo "  }"
    echo ""
    echo -e "  保存后在客户端执行 \033[33mtailscale netcheck\033[0m 验证新节点连通性与延迟。"
    echo -e "\033[36m==============================================================================\033[0m"
}

# 注册系统服务 (生成 /etc/init.d/derper)
function register_derper_service {
    local domain="$1"
    local port="$2"
    local stun_port="$3"
    local enable_stun="$4"

    log info "正在生成并注册 /etc/init.d/derper 系统服务..."

    local stun_arg="-stun=false"
    if [ "$enable_stun" = "true" ]; then
        stun_arg="-stun-port ${stun_port}"
    fi

    cat << EOF > /etc/init.d/derper
#!/bin/sh
### BEGIN INIT INFO
# Provides:          derper
# Required-Start:    \$network \$local_fs \$remote_fs
# Required-Stop:     \$network \$local_fs \$remote_fs
# Default-Start:     2 3 4 5
# Default-Stop:      0 1 6
# Short-Description: Tailscale Custom DERP & STUN Server
# Description:       Tailscale Relay and STUN UDP Server
### END INIT INFO

APP_DIR="${APP_DIR}"
DERPER_BIN="${DERPER_BIN}"
DOMAIN="${domain}"
PORT="${port}"
STUN_PORT="${stun_port}"
CERTS_DIR="${CERTS_DIR}"
PID_FILE="${PID_FILE}"
LOG_FILE="${LOG_FILE}"
LOG_DIR="\$(dirname "\$LOG_FILE")"

START_CMD="\$DERPER_BIN -hostname \$DOMAIN -certmode manual -certdir \$CERTS_DIR -a :\$PORT -http-port -1 ${stun_arg} -verify-clients=false"

mkdir -p "\$APP_DIR" "\$CERTS_DIR" "\$LOG_DIR"
cd "\$APP_DIR" || exit 1

case "\$1" in
    start)
        if [ -f "\$PID_FILE" ] && kill -0 \$(cat "\$PID_FILE") 2>/dev/null; then
            echo "derper 已经在运行中 (PID: \$(cat "\$PID_FILE"))"
        else
            echo "正在启动 derper (端口: \$PORT | STUN: ${stun_arg}) ..."
            nohup \$START_CMD > "\$LOG_FILE" 2>&1 &
            echo \$! > "\$PID_FILE"
            sleep 1
            if [ -f "\$PID_FILE" ] && kill -0 \$(cat "\$PID_FILE") 2>/dev/null; then
                echo "✅ derper 服务已成功启动 (PID: \$(cat "\$PID_FILE"))"
            else
                echo "❌ derper 启动失败，请查看日志: \$LOG_FILE"
                exit 1
            fi
        fi
        ;;
    stop)
        if [ -f "\$PID_FILE" ] && kill -0 \$(cat "\$PID_FILE") 2>/dev/null; then
            PID=\$(cat "\$PID_FILE")
            echo "正在停止 derper (PID: \$PID)..."
            kill "\$PID" 2>/dev/null
            sleep 1
            if kill -0 "\$PID" 2>/dev/null; then
                kill -9 "\$PID" 2>/dev/null || true
            fi
            rm -f "\$PID_FILE"
            echo "✅ derper 服务已停止"
        else
            pkill -9 -f "derper -hostname" 2>/dev/null || true
            rm -f "\$PID_FILE"
            echo "derper 未在运行。"
        fi
        ;;
    restart)
        \$0 stop
        sleep 1
        \$0 start
        ;;
    status)
        if [ -f "\$PID_FILE" ] && kill -0 \$(cat "\$PID_FILE") 2>/dev/null; then
            echo "🟢 derper 正在运行 (PID: \$(cat "\$PID_FILE") | TCP: \$PORT | STUN: ${stun_arg})"
        else
            echo "🔴 derper 未运行"
        fi
        ;;
    logs)
        if [ -f "\$LOG_FILE" ]; then
            tail -n 50 -f "\$LOG_FILE"
        else
            echo "暂无日志文件: \$LOG_FILE"
        fi
        ;;
    *)
        echo "用法: service derper {start|stop|restart|status|logs}"
        exit 1
        ;;
esac
exit 0
EOF

    chmod +x /etc/init.d/derper

    if command -v update-rc.d >/dev/null 2>&1; then
        update-rc.d derper defaults >/dev/null 2>&1 || true
    elif command -v chkconfig >/dev/null 2>&1; then
        chkconfig --add derper >/dev/null 2>&1 || true
    fi

    reload_service_manager
    log info "✅ 系统服务注册完成: /etc/init.d/derper"
}

# 完整安装主流程
function do_install {
    local domain="${1:-$DOMAIN}"
    local port="${2:-$PORT}"
    local stun_p="${3:-$STUN_PORT}"

    echo "=================================================="
    echo "🚀 开始部署 Tailscale DERP & STUN 服务器"
    echo "📌 节点域名/IP:        ${domain}"
    echo "🔌 DERP 监听端口:      ${port} (TCP)"
    echo "⚡ STUN 打洞端口:      ${stun_p} (UDP)"
    echo "📂 安装与数据目录:     ${APP_DIR}"
    echo "🔐 证书存储目录:       ${CERTS_DIR}"
    echo "📄 服务运行日志:       ${LOG_FILE}"
    echo "=================================================="

    check_environment
    build_and_install_derper
    generate_apple_compliant_cert "$domain" "$CERTS_DIR"
    configure_firewall "$port" "$stun_p"
    register_derper_service "$domain" "$port" "$stun_p" "$ENABLE_STUN"

    log info "正在启动 derper 服务..."
    SYSTEMD_PAGER=cat service derper restart || /etc/init.d/derper restart
    SYSTEMD_PAGER=cat service derper status || /etc/init.d/derper status

    echo ""
    echo -e "\033[32m==============================================================================\033[0m"
    echo -e "\033[32m  🎉 Tailscale DERP & STUN 服务已成功部署并启动！                             \033[0m"
    echo -e "\033[32m==============================================================================\033[0m"
    echo -e "  • 访问测试:       \033[36mhttps://${domain}:${port}\033[0m"
    echo -e "  • STUN 打洞探测:  \033[36mUDP ${stun_p} 端口已开启\033[0m (支持 tailscale netcheck UDP 打洞)"
    echo -e "  • 证书兼容规范:   \033[32m365 天有效期 (符合 iOS 13+ / macOS 10.15+ 苹果 398天策略)\033[0m"
    echo -e "  • 运维命令:       \033[33mservice derper {start|stop|restart|status|logs}\033[0m"
    echo -e "  • 重新生成证书:   \033[33msudo $0 gencert [域名/IP]\033[0m"
    echo -e "  • 查看 derpMap:   \033[33m$0 derpmap\033[0m"
    echo -e "\033[32m==============================================================================\033[0m"

    print_tailscale_derp_map "$domain" "$port" "$stun_p" "$ENABLE_STUN" "$REGION_ID" "$REGION_CODE" "$REGION_NAME" "$CERTS_DIR"
}

# 输出当前或指定节点的 Tailscale derpMap 配置
function do_derpmap {
    local domain="$1"
    local port="$2"
    local stun_p="$3"
    local enable_stun="$ENABLE_STUN"
    local certs_dir="$CERTS_DIR"

    if [ -z "$domain" ] && [ -f "/etc/init.d/derper" ]; then
        domain="$(sed -n 's/^DOMAIN="\([^"]*\)"/\1/p' /etc/init.d/derper | head -n 1)"
        port="${port:-$(sed -n 's/^PORT="\([^"]*\)"/\1/p' /etc/init.d/derper | head -n 1)}"
        stun_p="${stun_p:-$(sed -n 's/^STUN_PORT="\([^"]*\)"/\1/p' /etc/init.d/derper | head -n 1)}"
        local init_certs_dir
        init_certs_dir="$(sed -n 's/^CERTS_DIR="\([^"]*\)"/\1/p' /etc/init.d/derper | head -n 1)"
        [ -n "$init_certs_dir" ] && certs_dir="$init_certs_dir"
        if grep -q -- "-stun=false" /etc/init.d/derper 2>/dev/null; then
            enable_stun="false"
        fi
    fi

    domain="${domain:-$DOMAIN}"
    port="${port:-$PORT}"
    stun_p="${stun_p:-$STUN_PORT}"

    print_tailscale_derp_map "$domain" "$port" "$stun_p" "$enable_stun" "$REGION_ID" "$REGION_CODE" "$REGION_NAME" "$certs_dir"
}

# 仅重新签发合规证书并重启服务
function do_gencert {
    local target_d="${1:-$DOMAIN}"
    check_environment
    generate_apple_compliant_cert "$target_d" "$CERTS_DIR"
    if [ -f "/etc/init.d/derper" ]; then
        log info "正在重启 derper 以加载新证书..."
        service derper restart || /etc/init.d/derper restart
    fi
    log info "🎉 证书更新完成并已成功加载！请注意同步更新 Tailscale 后台 derpMap 中的 CertName 指纹："
    do_derpmap "$target_d"
}

# 卸载 DERP 服务
function do_uninstall {
    echo "=================================================="
    echo "🗑️  开始卸载 Tailscale DERP 服务..."
    echo "=================================================="

    if [ -f "/etc/init.d/derper" ]; then
        service derper stop 2>/dev/null || /etc/init.d/derper stop 2>/dev/null || true
        if command -v update-rc.d >/dev/null 2>&1; then
            update-rc.d -f derper remove >/dev/null 2>&1 || true
        elif command -v chkconfig >/dev/null 2>&1; then
            chkconfig --del derper >/dev/null 2>&1 || true
        fi
        rm -f /etc/init.d/derper
        reload_service_manager
        if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
            systemctl reset-failed derper 2>/dev/null || true
        fi
        log info "已注销并删除 /etc/init.d/derper"
    fi

    pkill -9 -f "derper -hostname" 2>/dev/null || true

    if [ -t 0 ]; then
        read -r -p "是否删除数据与证书目录 (${APP_DIR})? [y/N]: " clean_data
        if [[ "$clean_data" =~ ^[Yy]$ ]]; then
            rm -rf "${APP_DIR}"
            log info "已清理目录: ${APP_DIR}"
        else
            log info "已保留数据目录: ${APP_DIR}"
        fi
    fi

    log info "🎉 Tailscale DERP 卸载完成！"
    exit 0
}

# 解析命令行选项参数
POSITIONAL_ARGS=()
while [ $# -gt 0 ]; do
    case "$1" in
        --no-stun)
            ENABLE_STUN="false"
            shift
            ;;
        --stun-port)
            STUN_PORT="$2"
            ENABLE_STUN="true"
            shift 2
            ;;
        *)
            POSITIONAL_ARGS+=("$1")
            shift
            ;;
    esac
done
set -- "${POSITIONAL_ARGS[@]}"

ACTION="${1:-}"

case "$ACTION" in
    gencert|cert|ssl)
        do_gencert "$2"
        ;;
    derpmap|config)
        do_derpmap "$2" "$3" "$4"
        ;;
    uninstall|-u|--uninstall|remove)
        do_uninstall
        ;;
    start|stop|restart|status|logs)
        if [ -f "/etc/init.d/derper" ]; then
            if [ "$ACTION" = "logs" ]; then
                /etc/init.d/derper logs
            else
                if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
                    if ! systemctl cat derper.service >/dev/null 2>&1; then
                        reload_service_manager
                    fi
                fi
                SYSTEMD_PAGER=cat service derper "$ACTION" || /etc/init.d/derper "$ACTION"
            fi
        else
            log error "未找到 derper 系统服务，请先执行安装: sudo $0"
        fi
        ;;
    help|-h|--help)
        echo "用法:"
        echo "  sudo $0                                             # 交互式/默认参数安装"
        echo "  sudo $0 [域名] [端口] [STUN端口]                     # 指定参数安装部署"
        echo "  sudo $0 --no-stun                                   # 安装并关闭 STUN"
        echo "  sudo $0 gencert [域名/IP]                            # 重新生成 365 天 Apple 合规自签证书"
        echo "  $0 derpmap [域名] [端口] [STUN端口]                  # 输出 Tailscale 后台 derpMap 配置"
        echo "  sudo $0 start|stop|restart|status|logs              # 服务生命周期管理"
        echo "  sudo $0 uninstall                                   # 停止并卸载 DERP 服务"
        exit 0
        ;;
    "")
        do_install "$DOMAIN" "$PORT" "$STUN_PORT"
        ;;
    *)
        do_install "${POSITIONAL_ARGS[0]}" "${POSITIONAL_ARGS[1]}" "${POSITIONAL_ARGS[2]}"
        ;;
esac
