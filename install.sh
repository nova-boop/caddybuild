#!/bin/sh
#
# Caddy 一键安装 / 服务管理脚本（Linux）
#
#   用法:
#     bash install.sh [子命令] [选项]
#     curl -fsSL https://raw.githubusercontent.com/nova-boop/caddybuild/main/install.sh | bash -s -- install
#
#   子命令: install(默认) upgrade uninstall enable disable start stop restart status logs help
#
#   环境要求: POSIX sh（Alpine 的 busybox ash 即可），curl 或 wget 二选一，systemd 或 OpenRC
#
set -e

SCRIPT_VERSION="1.0.0"

# ────────────────────────── 来源 ──────────────────────────
REPO="nova-boop/caddybuild"
DEFAULT_TAG="caddy-v2.11.9-naive"

# ────────────────────────── 固定目录布局 ──────────────────────────
BASE_DIR="/opt/caddy"
CONF_DIR="$BASE_DIR/config"
DATA_DIR="$BASE_DIR/data"
LOG_DIR="$BASE_DIR/log"
CADDYFILE="$CONF_DIR/Caddyfile"
BIN_PATH="/usr/local/bin/caddy"
WEB_ROOT="/var/www/html"

# ────────────────────────── 服务账号 ──────────────────────────
SERVICE_USER="caddy"
SERVICE_GROUP="caddy"

# ────────────────────────── 服务文件 ──────────────────────────
SYSTEMD_UNIT="/etc/systemd/system/caddy.service"
OPENRC_INIT="/etc/init.d/caddy"
OPENRC_CONF="/etc/conf.d/caddy"

# ────────────────────────── 输出 ──────────────────────────
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
	C_RED='\033[0;31m'
	C_GRN='\033[0;32m'
	C_YEL='\033[0;33m'
	C_BLU='\033[0;34m'
	C_OFF='\033[0m'
else
	C_RED='' C_GRN='' C_YEL='' C_BLU='' C_OFF=''
fi

info() { printf "%b\n" "${C_BLU}[INFO]${C_OFF} $*"; }
ok()   { printf "%b\n" "${C_GRN}[ OK ]${C_OFF} $*"; }
warn() { printf "%b\n" "${C_YEL}[WARN]${C_OFF} $*"; }
err()  { printf "%b\n" "${C_RED}[FAIL]${C_OFF} $*" >&2; }
die()  { err "$*"; exit 1; }

have() { command -v "$1" >/dev/null 2>&1; }

# ────────────────────────── 参数 ──────────────────────────
CMD="install"
TAG=""
DL_URL=""
FROM_FILE=""
MIRROR=""
NO_START=0
FORCE=0
PURGE=0
ADMIN_PORT="2019"

usage() {
	cat <<EOF
Caddy 一键安装 / 服务管理脚本 v${SCRIPT_VERSION}

用法:
  bash install.sh [子命令] [选项]

子命令:
  install     安装 Caddy 并配置开机自启（默认）
  upgrade     升级到 --version 指定的版本
  uninstall   卸载（加 --purge 连数据目录和服务账号一起删）
  enable      启用开机自启
  disable     取消开机自启
  start       启动
  stop        停止
  restart     重启
  status      查看运行状态
  logs        跟踪日志
  help        显示本帮助

选项:
  -v, --version <tag>   release 标签，默认 ${DEFAULT_TAG}
  -u, --url <url>       直接指定下载地址（跳过版本推导）
  -f, --from-file <p>   从本地文件安装（离线 / 内网分发）
  -m, --mirror <pfx>    下载镜像前缀，如 https://ghproxy.net/（失败自动回退直连）
      --no-start        安装完成后不启动
      --force           覆盖已存在的 Caddyfile（默认备份为 .bak.<时间戳>）
      --purge           uninstall 时一并删除数据目录与服务账号
  -h, --help            显示本帮助

目录布局（固定）:
  ${BIN_PATH}
  ${CONF_DIR}/Caddyfile
  ${DATA_DIR}
  ${LOG_DIR}

示例:
  bash install.sh install
  bash install.sh install -m https://ghproxy.net/
  bash install.sh install -f ./caddy_linux_amd64
  bash install.sh upgrade -v caddy-v2.11.9-naive
EOF
}

parse_args() {
	while [ $# -gt 0 ]; do
		case "$1" in
			install | upgrade | uninstall | enable | disable | start | stop | restart | status | logs | help)
				CMD="$1" ;;
			-v | --version) TAG="${2:-}"; shift ;;
			-u | --url)     DL_URL="${2:-}"; shift ;;
			-f | --from-file) FROM_FILE="${2:-}"; shift ;;
			-m | --mirror)  MIRROR="${2:-}"; shift ;;
			--admin-port)   ADMIN_PORT="${2:-}"; shift ;;
			--no-start)     NO_START=1 ;;
			--force)        FORCE=1 ;;
			--purge)        PURGE=1 ;;
			-h | --help)    CMD="help" ;;
			*) die "未知参数: $1（用 --help 看用法）" ;;
		esac
		shift
	done
	[ -n "$TAG" ] || TAG="$DEFAULT_TAG"
}

# ────────────────────────── 环境探测 ──────────────────────────
need_root() {
	[ "$(id -u)" -eq 0 ] || die "需要 root 权限，请用: sudo bash $0 ${CMD}"
}

detect_arch() {
	case "$(uname -m)" in
		x86_64 | amd64)   echo "amd64" ;;
		aarch64 | arm64)  echo "arm64" ;;
		armv7l | armv7)   echo "arm" ;;
		armv6l | armv6 | arm)
			echo "arm"
			warn "检测到 ARMv6，release 里的 arm 二进制为 ARMv7，可能无法运行" >&2 ;;
		*) return 1 ;;
	esac
}

detect_init() {
	if [ -d /run/systemd/system ] && have systemctl; then
		echo "systemd"
	elif [ -x /sbin/openrc-run ] || have rc-service; then
		echo "openrc"
	else
		echo "none"
	fi
}

have_downloader() {
	have curl || have wget
}

# 服务管理类命令必须有 init 系统（结果放全局 INIT_SYS）
INIT_SYS=""
require_init() {
	INIT_SYS="$(detect_init)"
	if [ "$INIT_SYS" = "none" ]; then
		die "未检测到 systemd 或 OpenRC，无法管理服务（当前系统可能跑在容器里）"
	fi
}

# ────────────────────────── 下载 ──────────────────────────
download_to() {
	_url="$1"
	_dest="$2"

	if have curl; then
		if [ -t 1 ]; then
			curl -fL --progress-bar --retry 3 --retry-delay 2 --connect-timeout 20 -o "$_dest" "$_url"
		else
			curl -fL -sS --retry 3 --retry-delay 2 --connect-timeout 20 -o "$_dest" "$_url"
		fi
	elif have wget; then
		if [ -t 1 ]; then
			wget --progress=bar:force:noscroll --tries=3 --timeout=20 -O "$_dest" "$_url"
		else
			wget -q --tries=3 --timeout=20 -O "$_dest" "$_url"
		fi
	else
		die "系统里没有 curl 也没有 wget，无法下载"
	fi
}

# 下载二进制：镜像优先，失败回退直连
fetch_binary() {
	_dest="$1"

	if [ -n "$FROM_FILE" ]; then
		[ -f "$FROM_FILE" ] || die "本地文件不存在: $FROM_FILE"
		info "使用本地文件: $FROM_FILE"
		cp "$FROM_FILE" "$_dest"
		return 0
	fi

	_arch="$(detect_arch)" || die "不支持的 CPU 架构: $(uname -m)"

	if [ -z "$DL_URL" ]; then
		DL_URL="https://github.com/${REPO}/releases/download/${TAG}/caddy_linux_${_arch}"
	fi
	info "下载地址: $DL_URL"

	if [ -n "$MIRROR" ]; then
		info "尝试镜像: ${MIRROR}${DL_URL}"
		if download_to "${MIRROR}${DL_URL}" "$_dest"; then
			return 0
		fi
		warn "镜像下载失败，回退直连"
		rm -f "$_dest"
	fi

	download_to "$DL_URL" "$_dest" || die "下载失败，请检查网络，或用 -m 指定镜像 / -f 指定本地文件"
}

verify_binary() {
	_file="$1"
	[ -s "$_file" ] || die "下载到的文件是空的"

	_size=$(wc -c < "$_file" | tr -d ' ')
	[ "$_size" -gt 1000000 ] || die "下载文件只有 ${_size} 字节，可能不是有效的二进制（多半是错误页）"

	chmod +x "$_file"
	"$_file" version >/dev/null 2>&1 || die "下载的二进制无法执行，拒绝安装"
}

# ────────────────────────── 用户与目录 ──────────────────────────
ensure_user() {
	if id "$SERVICE_USER" >/dev/null 2>&1; then
		ok "服务账号已存在: $SERVICE_USER"
		return 0
	fi

	if have useradd; then
		# RHEL / Fedora / Arch / openSUSE
		useradd --system --home-dir "$DATA_DIR" --shell /usr/sbin/nologin \
			--no-create-home --user-group "$SERVICE_USER"
	elif have adduser; then
		# Debian 的 adduser 用长选项，busybox(Alpine) 只认短选项
		adduser --system --group --home "$DATA_DIR" --no-create-home \
			--disabled-password --shell /sbin/nologin "$SERVICE_USER" 2>/dev/null \
			|| {
				addgroup -S "$SERVICE_GROUP" 2>/dev/null || true
				adduser -S -D -H -h "$DATA_DIR" -s /sbin/nologin -G "$SERVICE_GROUP" "$SERVICE_USER"
			}
	else
		die "没有 useradd / adduser，无法创建服务账号"
	fi

	# 兜底: 账号建了但组没建的情况
	if ! grep -q "^${SERVICE_GROUP}:" /etc/group 2>/dev/null; then
		if have groupadd; then
			groupadd --system "$SERVICE_GROUP"
		elif have addgroup; then
			addgroup -S "$SERVICE_GROUP"
		fi
	fi
	ok "已创建服务账号: $SERVICE_USER"
}

ensure_dirs() {
	for _d in "$BASE_DIR" "$CONF_DIR" "$DATA_DIR" "$LOG_DIR"; do
		mkdir -p "$_d"
		chown "$SERVICE_USER:$SERVICE_GROUP" "$_d" 2>/dev/null || true
	done
	chmod 0755 "$BASE_DIR" "$CONF_DIR"
	chmod 0750 "$DATA_DIR" "$LOG_DIR"
	mkdir -p "$WEB_ROOT"
	[ -d "$WEB_ROOT" ] || die "无法创建 $WEB_ROOT"
}

# ────────────────────────── 默认 Caddyfile ──────────────────────────
write_default_caddyfile() {
	[ -f "$CADDYFILE" ] && return 0
	[ "$FORCE" -eq 1 ] && { rm -f "$CADDYFILE"; }

	cat > "$CADDYFILE" <<'EOF'
# ==============================================================
#  Caddy 默认配置
#
#  配置文件:  /opt/caddy/config/Caddyfile
#  数据目录:  /opt/caddy/data
#  日志目录:  /opt/caddy/log
#  生效方式:  bash install.sh reload   或
#             /usr/local/bin/caddy reload --config /opt/caddy/config/Caddyfile --force
#
#  其它站点配置可拆到同目录的 *.caddy 文件，在下面用 import 引入
# ==============================================================

{
	# 管理 API 只监听本机
	admin 127.0.0.1:2019
}

# 默认站点: HTTP :80 + 静态文件目录
# 注意: 本编译版只带 gzip / zstd 两种压缩编码器，没有 br（brotli）
:80 {
	root * /var/www/html
	file_server browse
	encode zstd gzip

	# 引入同目录下的其它站点配置（把 *.caddy 放进来后取消注释）
	# import /opt/caddy/config/*.caddy
}

# --------------------------------------------------------------
# 上 HTTPS 站点示例: 把域名换成自己的，ACME 证书自动签发和续期
# 前提是域名已解析到本机，且 80/443 端口未被占用
# --------------------------------------------------------------
# example.com {
# 	root * /var/www/html
# 	file_server browse
# 	encode zstd gzip
# }

# --------------------------------------------------------------
# 前向代理示例（本编译版内置 klzgrad/forwardproxy 的 naive 分支）
#
#   警告: 不配 basic_auth / acl 就是公开代理，会被滥用。
#         务必同时设置认证与访问控制。
#
#   forward_proxy 必须监听 :443 才能代理任意目标的 CONNECT
# --------------------------------------------------------------
# :443 {
# 	forward_proxy {
# 		basic_auth myuser 替换成你的密码
# 		ports 80 443
# 		hide_ip
# 		hide_via
# 		acl {
# 			deny 192.168.0.0/16 10.0.0.0/8
# 			allow all
# 		}
# 	}
# }
EOF

	chown "$SERVICE_USER:$SERVICE_GROUP" "$CADDYFILE" 2>/dev/null || true
	chmod 0640 "$CADDYFILE"
	ok "已写入默认配置: $CADDYFILE"
}
# ────────────────────────── 服务文件 ──────────────────────────
write_systemd_unit() {
	cat > "$SYSTEMD_UNIT" <<EOF
[Unit]
Description=Caddy
Documentation=https://caddyserver.com/docs/
After=network.target nss-lookup.target

[Service]
Type=notify
User=$SERVICE_USER
Group=$SERVICE_GROUP
ExecStartPre=$BIN_PATH validate --config $CADDYFILE --adapter caddyfile
ExecStart=$BIN_PATH run --environ --config $CADDYFILE
ExecReload=$BIN_PATH reload --config $CADDYFILE --force
TimeoutStopSec=5s
LimitNOFILE=1048576
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
NoNewPrivileges=true
ProtectHome=true
ProtectSystem=full
ReadWritePaths=$DATA_DIR $LOG_DIR

[Install]
WantedBy=multi-user.target
EOF
	ok "已写入 systemd unit: $SYSTEMD_UNIT"
}

write_openrc_service() {
	mkdir -p /etc/conf.d
	cat > "$OPENRC_CONF" <<EOF
command_user="$SERVICE_USER:$SERVICE_GROUP"
command_args="run --environ --config $CADDYFILE"
output_log="$LOG_DIR/caddy.stdout.log"
error_log="$LOG_DIR/caddy.stderr.log"
respawn_delay=3
respawn_max=0
EOF
	chmod 0644 "$OPENRC_CONF"

	cat > "$OPENRC_INIT" <<'EOF'
#!/sbin/openrc-run
# Caddy web server
name="caddy"
description="Caddy web server"

command="/usr/local/bin/caddy"
command_args="${command_args:-run --environ --config /opt/caddy/config/Caddyfile}"
command_user="${command_user:-caddy:caddy}"
supervisor="supervise-daemon"
output_log="${output_log:-/opt/caddy/log/caddy.stdout.log}"
error_log="${error_log:-/opt/caddy/log/caddy.stderr.log}"
respawn_delay="${respawn_delay:-3}"
respawn_max="${respawn_max:-0}"

depend() {
	need net
	use logger
}

start_pre() {
	checkpath --directory --owner caddy --mode 0750 /opt/caddy/data
	checkpath --directory --owner caddy --mode 0750 /opt/caddy/log
}
EOF
	chmod 0755 "$OPENRC_INIT"
	ok "已写入 OpenRC 服务: $OPENRC_INIT + $OPENRC_CONF"
}

# ────────────────────────── 服务操作 ──────────────────────────
service_exists() {
	_init="$1"
	case "$_init" in
		systemd) systemctl list-unit-files 2>/dev/null | grep -q '^caddy\.service' ;;
		openrc)  [ -f "$OPENRC_INIT" ] ;;
		*)       return 1 ;;
	esac
}

svc_enable() {
	case "$1" in
		systemd)
			systemctl daemon-reload
			systemctl enable caddy >/dev/null 2>&1
			;;
		openrc)
			rc-update add caddy default >/dev/null 2>&1
			;;
		*) return 1 ;;
	esac
}

svc_disable() {
	case "$1" in
		systemd) systemctl disable caddy >/dev/null 2>&1 || true ;;
		openrc)  rc-update del caddy default >/dev/null 2>&1 || true ;;
		*) return 1 ;;
	esac
}

svc_start() {
	case "$1" in
		systemd) systemctl start caddy ;;
		openrc)  rc-service caddy start ;;
		*) return 1 ;;
	esac
}

svc_stop() {
	case "$1" in
		systemd) systemctl stop caddy || true ;;
		openrc)  rc-service caddy stop || true ;;
		*) return 1 ;;
	esac
}

svc_restart() {
	case "$1" in
		systemd) systemctl restart caddy ;;
		openrc)  rc-service caddy restart ;;
		*) return 1 ;;
	esac
}

svc_status() {
	case "$1" in
		systemd) systemctl status caddy --no-pager -l ;;
		openrc)  rc-service caddy status ;;
		*) return 1 ;;
	esac
}

svc_is_active() {
	case "$1" in
		systemd) systemctl is-active --quiet caddy ;;
		openrc)  rc-service caddy status >/dev/null 2>&1 ;;
		*) return 1 ;;
	esac
}

# ────────────────────────── 端口检查 ──────────────────────────
check_ports() {
	_msg=""
	for _p in 80 443 "$ADMIN_PORT"; do
		if have ss && ss -tln 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${_p}\$"; then
			_msg="${_msg} ${_p}"
		elif have netstat && netstat -tln 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${_p}\$"; then
			_msg="${_msg} ${_p}"
		fi
	done
	if [ -n "$_msg" ]; then
		warn "端口已被占用:${_msg} —— Caddy 可能起不来，先停掉占用进程或改配置里的监听端口"
	fi
}

# ────────────────────────── 子命令实现 ──────────────────────────
do_install() {
	need_root
	have_downloader || die "需要 curl 或 wget，请先安装: apt install curl / dnf install curl / apk add curl"

	_init="$(detect_init)"
	info "init 系统: $_init"
	info "安装目录: $BASE_DIR"

	ensure_user
	ensure_dirs
	write_default_caddyfile

	_tmp="$(mktemp "${TMPDIR:-/tmp}/caddy.XXXXXX")"
	trap 'rm -f "$_tmp"' EXIT INT TERM

	fetch_binary "$_tmp"
	verify_binary "$_tmp"

	if [ -f "$BIN_PATH" ]; then
		_backup="${BIN_PATH}.bak.$(date +%Y%m%d%H%M%S)"
		cp -p "$BIN_PATH" "$_backup"
		warn "已备份旧二进制到 $_backup"
	fi
	install -m 0755 "$_tmp" "$BIN_PATH" 2>/dev/null || {
		cp "$_tmp" "$BIN_PATH" && chmod 0755 "$BIN_PATH"
	}
	rm -f "$_tmp"
	trap - EXIT INT TERM
	ok "已安装: $BIN_PATH"
	"$BIN_PATH" version || true

	# 用 caddy 自己格式化默认配置，避免 "not formatted" 告警
	if [ -f "$CADDYFILE" ]; then
		"$BIN_PATH" fmt --overwrite "$CADDYFILE" >/dev/null 2>&1 || true
	fi

	case "$_init" in
		systemd) write_systemd_unit ;;
		openrc)  write_openrc_service ;;
		none)
			warn "未识别到 systemd 或 OpenRC，只安装了二进制"
			info "手动启动: $BIN_PATH run --config $CADDYFILE"
			return 0
			;;
	esac

	# 已经在跑的话先停掉再替换
	if service_exists "$_init" && svc_is_active "$_init"; then
		svc_stop "$_init" || true
	fi

	svc_enable "$_init"
	ok "已设置开机自启"

	if [ "$NO_START" -eq 1 ]; then
		info "按要求未启动服务"
		return 0
	fi

	check_ports
	if "$BIN_PATH" validate --config "$CADDYFILE" --adapter caddyfile >/dev/null 2>&1; then
		ok "配置校验通过"
	else
		warn "配置校验未通过，仍尝试启动（详情: $BIN_PATH validate --config $CADDYFILE）"
	fi

	svc_start "$_init"
	sleep 2
	if svc_status "$_init" >/dev/null 2>&1; then
		ok "服务已启动"
	else
		warn "服务启动异常，用 'bash $0 logs' 看日志"
	fi
	info "管理 API: http://127.0.0.1:${ADMIN_PORT}"
}

do_upgrade() {
	need_root
	[ -f "$BIN_PATH" ] || die "尚未安装，先执行: bash $0 install"
	_old="$("$BIN_PATH" version 2>/dev/null | head -1)"
	info "当前版本: $_old"

	_tmp="$(mktemp "${TMPDIR:-/tmp}/caddy.XXXXXX")"
	trap 'rm -f "$_tmp"' EXIT INT TERM
	fetch_binary "$_tmp"
	verify_binary "$_tmp"

	_backup="${BIN_PATH}.bak.$(date +%Y%m%d%H%M%S)"
	cp -p "$BIN_PATH" "$_backup"
	install -m 0755 "$_tmp" "$BIN_PATH" 2>/dev/null || { cp "$_tmp" "$BIN_PATH" && chmod 0755 "$BIN_PATH"; }
	rm -f "$_tmp"
	trap - EXIT INT TERM
	ok "已升级到: $("$BIN_PATH" version | head -1)  （旧版备份在 $_backup）"

	_init="$(detect_init)"
	if service_exists "$_init"; then
		svc_restart "$_init" && ok "服务已重启"
	fi
}

do_uninstall() {
	need_root
	_init="$(detect_init)"

	if service_exists "$_init"; then
		svc_stop "$_init" || true
		svc_disable "$_init" || true
		info "已停止并取消自启"
	fi

	rm -f "$SYSTEMD_UNIT" "$OPENRC_INIT" "$OPENRC_CONF"
	[ "$_init" = "systemd" ] && systemctl daemon-reload 2>/dev/null || true
	rm -f "$BIN_PATH"
	ok "已卸载二进制与服务文件"

	if [ "$PURGE" -eq 1 ]; then
		rm -rf "$BASE_DIR"
		if have userdel; then
			userdel "$SERVICE_USER" 2>/dev/null || true
		elif have deluser; then
			deluser "$SERVICE_USER" 2>/dev/null || true
		fi
		if [ "$SERVICE_USER" != "$SERVICE_GROUP" ]; then
			if have groupdel; then
				groupdel "$SERVICE_GROUP" 2>/dev/null || true
			elif have delgroup; then
				delgroup "$SERVICE_GROUP" 2>/dev/null || true
			fi
		fi
		ok "已删除 $BASE_DIR 与服务账号"
	else
		info "配置和数据保留在 $BASE_DIR，要彻底清除请加 --purge"
	fi
}

do_status() {
	_init="$(detect_init)"
	if [ -f "$BIN_PATH" ]; then
		ok "已安装: $("$BIN_PATH" version 2>/dev/null | head -1)"
	else
		warn "未安装"
	fi
	echo
	case "$_init" in
		systemd) svc_status systemd || true ;;
		openrc)  svc_status openrc || true ;;
		*)       info "无 init 系统" ;;
	esac
	echo
	info "监听端口:"
	if have ss; then
		ss -tlnp 2>/dev/null | grep -i caddy || echo "  （无）"
	elif have netstat; then
		netstat -tlnp 2>/dev/null | grep -i caddy || echo "  （无）"
	else
		echo "  （ss/netstat 不可用）"
	fi
}

do_logs() {
	_init="$(detect_init)"
	case "$_init" in
		systemd) exec journalctl -u caddy -f -n 100 ;;
		openrc)  exec tail -f "$LOG_DIR/caddy.stdout.log" ;;
		*)       die "无 init 系统，直接看日志文件: $LOG_DIR" ;;
	esac
}

# ────────────────────────── 入口 ──────────────────────────
parse_args "$@"

case "$CMD" in
	help)      usage ;;
	install)   do_install ;;
	upgrade)   do_upgrade ;;
	uninstall) do_uninstall ;;
	enable)    need_root; require_init; svc_enable "$INIT_SYS" && ok "已启用开机自启" ;;
	disable)   need_root; require_init; svc_disable "$INIT_SYS" && ok "已取消开机自启" ;;
	start)     need_root; require_init; svc_start "$INIT_SYS" && ok "已启动" ;;
	stop)      need_root; require_init; svc_stop "$INIT_SYS" && ok "已停止" ;;
	restart)   need_root; require_init; svc_restart "$INIT_SYS" && ok "已重启" ;;
	status)    do_status ;;
	logs)      do_logs ;;
	*)         usage; exit 1 ;;
esac
