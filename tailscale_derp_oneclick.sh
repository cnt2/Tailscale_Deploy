#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LOG_FILE="${SCRIPT_DIR}/tailscale_derp_install_$(date +%Y%m%d_%H%M%S).log"
ACL_FILE="/root/tailscale_derp_acl_snippet.json"
CERT_DIR="/etc/derp"
SERVICE_FILE="/etc/systemd/system/derp.service"
CURRENT_STEP=0
TOTAL_STEPS=10
GO_FALLBACK_VERSION="1.24.2"

log() {
  printf '%s\n' "$*"
}

die() {
  log "错误：$*"
  exit 1
}

step() {
  CURRENT_STEP=$((CURRENT_STEP + 1))
  local remaining=$((TOTAL_STEPS - CURRENT_STEP))
  local percent=$((CURRENT_STEP * 100 / TOTAL_STEPS))
  log ""
  log "[$CURRENT_STEP/$TOTAL_STEPS | ${percent}% | 剩余 ${remaining} 步] 正在执行：$1"
}

on_error() {
  local exit_code=$?
  log ""
  log "错误：部署在第 ${CURRENT_STEP}/${TOTAL_STEPS} 步中断。"
  log "日志文件：${LOG_FILE}"
  exit "$exit_code"
}

trap on_error ERR

require_root() {
  [[ ${EUID} -eq 0 ]] || die "请使用 root 身份运行此脚本。"
}

require_systemd() {
  command -v systemctl >/dev/null 2>&1 || die "缺少 systemctl，无法继续。"
  [[ -d /run/systemd/system ]] || die "当前系统未使用 systemd，无法继续。"
}

require_apt() {
  command -v apt-get >/dev/null 2>&1 || die "此脚本仅支持带 apt-get 的 Ubuntu 或 Debian。"
}

prompt_text() {
  local __var_name="$1"
  local prompt="$2"
  local default="${3-}"
  local value=""

  while true; do
    if [[ -n "$default" ]]; then
      read -r -p "${prompt} [${default}]: " value || exit 1
      value="${value:-$default}"
    else
      read -r -p "${prompt}: " value || exit 1
    fi

    if [[ -n "$value" ]]; then
      printf -v "$__var_name" '%s' "$value"
      return 0
    fi

    log "输入不能为空。"
  done
}

prompt_optional() {
  local __var_name="$1"
  local prompt="$2"
  local default_hint="$3"
  local value=""

  read -r -p "${prompt} [${default_hint}]: " value || exit 1
  printf -v "$__var_name" '%s' "$value"
}

prompt_yes_no() {
  local __var_name="$1"
  local prompt="$2"
  local default="$3"
  local suffix=""
  local value=""

  case "$default" in
    Y|y) suffix="[Y/n]" ;;
    N|n) suffix="[y/N]" ;;
    *) die "脚本内部错误：yes/no 默认值 '${default}' 不合法。" ;;
  esac

  while true; do
    read -r -p "${prompt} ${suffix}: " value || exit 1
    value="${value:-$default}"

    case "$value" in
      Y|y|yes|YES|Yes)
        printf -v "$__var_name" '%s' "yes"
        return 0
        ;;
      N|n|no|NO|No)
        printf -v "$__var_name" '%s' "no"
        return 0
        ;;
      是|好|1)
        printf -v "$__var_name" '%s' "yes"
        return 0
        ;;
      否|不|0)
        printf -v "$__var_name" '%s' "no"
        return 0
        ;;
      *)
        log "请输入 y/n，或者输入 是/否。"
        ;;
    esac
  done
}

prompt_ipv4() {
  local __var_name="$1"
  local prompt="$2"
  local value=""
  local octet=""
  local valid="yes"

  while true; do
    read -r -p "${prompt}: " value || exit 1

    if [[ ! "$value" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
      log "请输入有效的 IPv4 地址。"
      continue
    fi

    valid="yes"
    IFS='.' read -r -a octets <<< "$value"
    for octet in "${octets[@]}"; do
      if (( octet < 0 || octet > 255 )); then
        valid="no"
        break
      fi
    done

    if [[ "$valid" == "yes" ]]; then
      printf -v "$__var_name" '%s' "$value"
      return 0
    fi

    log "请输入有效的 IPv4 地址。"
  done
}

prompt_port() {
  local __var_name="$1"
  local prompt="$2"
  local default="$3"
  local value=""

  while true; do
    read -r -p "${prompt} [${default}]: " value || exit 1
    value="${value:-$default}"

    if [[ "$value" =~ ^[0-9]+$ ]] && (( value >= 1 && value <= 65535 )); then
      printf -v "$__var_name" '%s' "$value"
      return 0
    fi

    log "请输入 1 到 65535 之间的端口号。"
  done
}

prompt_positive_int() {
  local __var_name="$1"
  local prompt="$2"
  local default="$3"
  local value=""

  while true; do
    read -r -p "${prompt} [${default}]: " value || exit 1
    value="${value:-$default}"

    if [[ "$value" =~ ^[0-9]+$ ]] && (( value > 0 )); then
      printf -v "$__var_name" '%s' "$value"
      return 0
    fi

    log "请输入大于 0 的整数。"
  done
}

detect_go_arch() {
  case "$(uname -m)" in
    x86_64|amd64)
      printf '%s' "amd64"
      ;;
    aarch64|arm64)
      printf '%s' "arm64"
      ;;
    *)
      die "不支持的 CPU 架构：$(uname -m)。"
      ;;
  esac
}

resolve_go_version() {
  local version=""

  if [[ -n "${GO_VERSION_OVERRIDE}" ]]; then
    printf '%s' "${GO_VERSION_OVERRIDE}"
    return 0
  fi

  version="$(curl -fsSL https://go.dev/VERSION?m=text 2>/dev/null | awk 'NR==1{sub(/^go/, "", $1); print $1; exit}')" || true

  if [[ -n "$version" ]]; then
    printf '%s' "$version"
  else
    printf '%s' "$GO_FALLBACK_VERSION"
  fi
}

bool_to_zh() {
  if [[ "$1" == "yes" ]]; then
    printf '%s' "是"
  else
    printf '%s' "否"
  fi
}

show_summary() {
  log ""
  log "配置摘要"
  log "- 公网 IPv4：${SERVER_IP}"
  log "- DERP 主机名：${DERP_HOSTNAME}"
  log "- DERP 端口：${DERP_PORT}"
  log "- 状态页端口：${HTTP_PORT}"
  log "- 区域 ID：${REGION_ID}"
  log "- 区域代码：${REGION_CODE}"
  log "- 区域名称：${REGION_NAME}"
  log "- 节点名称：${NODE_NAME}"
  log "- 保留官方 DERP 兜底：$(bool_to_zh "${KEEP_OFFICIAL_FALLBACK}")"
  log "- UFW 运行中时自动放行端口：$(bool_to_zh "${AUTO_CONFIGURE_UFW}")"
  log "- Go 处理方式：${GO_INSTALL_MODE_TEXT}"
  log ""
  log "当前还没有对系统做任何修改。"
}

require_root
require_apt
require_systemd

log "Tailscale DERP 一键部署脚本"
log "脚本会先询问所有需要自定义的内容，确认后再开始真正部署。"

prompt_ipv4 SERVER_IP "请输入这台服务器的公网 IPv4"
prompt_text DERP_HOSTNAME "请输入自签证书使用的假域名" "derp.myself.com"
prompt_port DERP_PORT "请输入 DERP 端口" "33445"
prompt_port HTTP_PORT "请输入状态页端口" "33446"

while [[ "$DERP_PORT" == "$HTTP_PORT" ]]; do
  log "DERP 端口和状态页端口不能相同。"
  prompt_port HTTP_PORT "请重新输入状态页端口" "33446"
done

prompt_positive_int REGION_ID "请输入 DERP 区域 ID" "901"
prompt_text REGION_CODE "请输入 DERP 区域代码" "Myself"
prompt_text REGION_NAME "请输入 DERP 区域名称" "Myself Derper"
prompt_text NODE_NAME "请输入 DERP 节点名称" "${REGION_ID}a"
prompt_yes_no KEEP_OFFICIAL_FALLBACK "如果你的自建节点不可用，是否保留官方 DERP 作为兜底？" "Y"
prompt_yes_no AUTO_CONFIGURE_UFW "如果检测到 UFW 正在运行，是否自动放行端口？" "Y"
prompt_yes_no AUTO_INSTALL_GO "是否自动安装或更新 Go 到 /usr/local/go？" "Y"

GO_VERSION_OVERRIDE=""
if [[ "$AUTO_INSTALL_GO" == "yes" ]]; then
  prompt_optional GO_VERSION_OVERRIDE "Go 版本号" "默认自动获取最新稳定版"
  if [[ -n "$GO_VERSION_OVERRIDE" && ! "$GO_VERSION_OVERRIDE" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
    die "Go 版本号格式不正确，应类似 1.24.2 或 1.25.0。"
  fi
  GO_INSTALL_MODE_TEXT="自动安装或更新 Go"
else
  GO_INSTALL_MODE_TEXT="使用系统现有 Go"
fi

if [[ "$KEEP_OFFICIAL_FALLBACK" == "yes" ]]; then
  OMIT_DEFAULT_REGIONS="false"
else
  OMIT_DEFAULT_REGIONS="true"
fi

show_summary
prompt_yes_no START_NOW "是否现在开始部署？" "N"

if [[ "$START_NOW" != "yes" ]]; then
  log "已取消，系统没有被修改。"
  exit 0
fi

exec > >(tee -a "$LOG_FILE") 2>&1

log ""
log "部署开始。日志文件：${LOG_FILE}"

step "执行预检查"
[[ "$DERP_PORT" != "$HTTP_PORT" ]] || die "DERP 端口和状态页端口不能相同。"
mkdir -p "$CERT_DIR"
if command -v ss >/dev/null 2>&1; then
  if ss -lnt 2>/dev/null | awk '{print $4}' | grep -Eq "(^|[.:])${DERP_PORT}$"; then
    die "端口 ${DERP_PORT} 已被占用。"
  fi
  if ss -lnt 2>/dev/null | awk '{print $4}' | grep -Eq "(^|[.:])${HTTP_PORT}$"; then
    die "端口 ${HTTP_PORT} 已被占用。"
  fi
else
  log "未找到 ss 命令，跳过本机端口占用检查。"
fi

step "安装依赖包"
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y wget git openssl curl tar python3 ca-certificates

step "安装或复用 Go"
if [[ "$AUTO_INSTALL_GO" == "yes" ]]; then
  GO_ARCH="$(detect_go_arch)"
  GO_VERSION="$(resolve_go_version)"
  GO_TARBALL="go${GO_VERSION}.linux-${GO_ARCH}.tar.gz"
  wget -O "/tmp/${GO_TARBALL}" "https://go.dev/dl/${GO_TARBALL}"
  rm -rf /usr/local/go
  tar -C /usr/local -xzf "/tmp/${GO_TARBALL}"
  install -m 0644 /dev/null /etc/profile.d/go-path.sh
  printf '%s\n' 'export PATH=/usr/local/go/bin:$PATH' >/etc/profile.d/go-path.sh
  ln -sf /usr/local/go/bin/go /usr/local/bin/go
  ln -sf /usr/local/go/bin/gofmt /usr/local/bin/gofmt
else
  command -v go >/dev/null 2>&1 || die "系统中没有 Go，请重新运行脚本并选择自动安装 Go。"
fi
export PATH=/usr/local/go/bin:/usr/local/bin:$PATH
go version

step "下载 derper 源码"
go install tailscale.com/cmd/derper@main
GOPATH_DIR="$(go env GOPATH)"
TS_MOD_DIR="$(ls -d "${GOPATH_DIR}"/pkg/mod/tailscale.com@* 2>/dev/null | sort -V | tail -n 1)"
[[ -n "$TS_MOD_DIR" ]] || die "找不到刚下载的 tailscale 模块目录。"

step "修改 derper 证书主机名检查"
TARGET_FILE="${TS_MOD_DIR}/cmd/derper/cert.go" python3 - <<'PY'
import os
import re
import sys
from pathlib import Path

path = Path(os.environ["TARGET_FILE"])
text = path.read_text()

if re.search(r'^\s*//\s*if hi\.ServerName != m\.hostname \{$', text, re.MULTILINE):
    print("cert.go 已经修改过，跳过")
    sys.exit(0)

pattern = re.compile(
    r'(?m)^([ \t]*)if hi\.ServerName != m\.hostname \{\n'
    r'[ \t]*return nil, fmt\.Errorf\("cert mismatch with hostname: %q", hi\.ServerName\)\n'
    r'[ \t]*\}\n'
)

match = pattern.search(text)
if not match:
    raise SystemExit("在 cert.go 中找不到要修改的主机名检查代码块")

indent = match.group(1)
replacement = (
    f"{indent}// if hi.ServerName != m.hostname {{\n"
    f"{indent}//     return nil, fmt.Errorf(\"cert mismatch with hostname: %q\", hi.ServerName)\n"
    f"{indent}// }}\n"
)

path.write_text(text[:match.start()] + replacement + text[match.end():])
print("cert.go 修改完成")
PY

step "编译 derper 可执行文件"
cd "${TS_MOD_DIR}/cmd/derper"
go build -o "${CERT_DIR}/derper"
[[ -x "${CERT_DIR}/derper" ]] || die "没有成功生成 derper 可执行文件。"

step "生成自签证书"
openssl req -x509 -newkey rsa:4096 -sha256 -days 3650 -nodes \
  -keyout "${CERT_DIR}/${DERP_HOSTNAME}.key" \
  -out "${CERT_DIR}/${DERP_HOSTNAME}.crt" \
  -subj "/CN=${DERP_HOSTNAME}" \
  -addext "subjectAltName=DNS:${DERP_HOSTNAME}"

step "写入 systemd 服务并启动 derper"
cat >"${SERVICE_FILE}" <<EOF
[Unit]
Description=TS Derper
After=network.target
Wants=network.target

[Service]
User=root
Restart=always
ExecStart=${CERT_DIR}/derper -hostname ${DERP_HOSTNAME} -a :${DERP_PORT} -http-port ${HTTP_PORT} -certmode manual -certdir ${CERT_DIR}
RestartPreventExitStatus=1

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable derp
systemctl restart derp
systemctl is-active --quiet derp || {
  journalctl -u derp -n 50 --no-pager
  die "derp 服务启动失败。"
}

step "配置防火墙并检查本机健康状态"
if [[ "$AUTO_CONFIGURE_UFW" == "yes" ]] && command -v ufw >/dev/null 2>&1; then
  if ufw status 2>/dev/null | grep -q '^Status: active'; then
    ufw allow "${DERP_PORT}/tcp"
    ufw allow "${DERP_PORT}/udp"
    ufw allow "${HTTP_PORT}/tcp"
  else
    log "检测到 UFW 已安装但未启用，跳过 UFW 规则配置。"
  fi
else
  log "跳过 UFW 规则配置。"
fi
if command -v ss >/dev/null 2>&1; then
  ss -lntup | grep -E ":${DERP_PORT}|:${HTTP_PORT}"
fi

HEALTH_OK="no"
for _attempt in $(seq 1 10); do
  if curl -fsS "http://127.0.0.1:${HTTP_PORT}/" >/dev/null; then
    HEALTH_OK="yes"
    break
  fi
  sleep 1
done
[[ "$HEALTH_OK" == "yes" ]] || die "本机健康检查失败：http://127.0.0.1:${HTTP_PORT}/ 无法访问。"

step "生成 ACL 配置片段并输出后续操作"
cat >"${ACL_FILE}" <<EOF
"derpMap": {
  "OmitDefaultRegions": ${OMIT_DEFAULT_REGIONS},
  "Regions": {
    "${REGION_ID}": {
      "RegionID": ${REGION_ID},
      "RegionCode": "${REGION_CODE}",
      "RegionName": "${REGION_NAME}",
      "Nodes": [
        {
          "Name": "${NODE_NAME}",
          "RegionID": ${REGION_ID},
          "DERPPort": ${DERP_PORT},
          "IPv4": "${SERVER_IP}",
          "InsecureForTests": true
        }
      ]
    }
  }
}
EOF

log ""
log "完成：DERP 服务已经启动。"
log ""
log "接下来你还需要手动做这些事："
log "1. 在云平台安全组中放行：${DERP_PORT}/tcp、${DERP_PORT}/udp、${HTTP_PORT}/tcp"
log "2. 用浏览器打开：http://${SERVER_IP}:${HTTP_PORT}/"
log "3. 从这个文件复制 ACL 片段：${ACL_FILE}"
log "4. 把该片段粘贴到 Tailscale 的 Access Controls"
log "5. 在任意一台 Tailscale 客户端执行：tailscale netcheck"
log ""
log "ACL 片段预览："
cat "${ACL_FILE}"
log ""
log "如果后面还有问题，请优先查看日志文件：${LOG_FILE}"
