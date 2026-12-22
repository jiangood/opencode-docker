#!/usr/bin/env bash
# OpenCode 容器入口：合并内置默认 → 启动 WebDAV（默认）→ 前台运行共享服务
# /root 为宿主挂载点，二进制与内置默认内容位于主目录之外（详见 README.md）
set -euo pipefail

# 自检：opencode 必须在 /usr/local/bin
if ! command -v opencode >/dev/null 2>&1; then
    echo "错误: 镜像内缺少 opencode 二进制（预期 /usr/local/bin/opencode）。" >&2
    echo "      请拉取最新镜像后重建容器：docker pull <镜像> && docker rm -f <容器>" >&2
    exit 1
fi

home=/root

# 合并缺失的默认配置与技能（不覆盖已有文件）
install -d -m 700 "${home}/.config/opencode"
if [ ! -f "${home}/.config/opencode/opencode.json" ]; then
    install -m 644 /opt/opencode/defaults/opencode.json "${home}/.config/opencode/opencode.json"
fi

# 服务密码：OPENCODE_PASSWORD 优先，否则持久化随机密码（需写入 service.json 才生效）
password_file="${home}/.config/opencode/server-password"
if [ -n "${OPENCODE_PASSWORD:-}" ]; then
    password_source="环境变量 OPENCODE_PASSWORD"
elif [ -n "${OPENCODE_SERVER_PASSWORD:-}" ]; then
    OPENCODE_PASSWORD="${OPENCODE_SERVER_PASSWORD}"
    export OPENCODE_PASSWORD
    password_source="环境变量 OPENCODE_SERVER_PASSWORD"
elif [ -s "${password_file}" ]; then
    OPENCODE_PASSWORD="$(tr -d '\r\n' < "${password_file}")"
    export OPENCODE_PASSWORD
    password_source="持久化文件 ${password_file}"
else
    OPENCODE_PASSWORD="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
    (umask 077; printf '%s' "${OPENCODE_PASSWORD}" > "${password_file}")
    export OPENCODE_PASSWORD
    password_source="已生成并保存到 ${password_file}"
fi

# 清理强制删除/重建遗留的 service.json（旧 pid 会与本入口进程冲突）
rm -f "${home}/.local/state/opencode/service.json"

# 同步共享服务配置（serve --service 读取 service.json）
opencode service set hostname 0.0.0.0 >/dev/null
opencode service set port 4096 >/dev/null
opencode service set password "${OPENCODE_PASSWORD}" >/dev/null

if [ -f /opt/opencode/defaults/AGENTS.md ] && [ ! -f "${home}/.config/opencode/AGENTS.md" ]; then
    install -m 644 /opt/opencode/defaults/AGENTS.md "${home}/.config/opencode/AGENTS.md"
fi
if [ -f /opt/opencode/defaults/AGENTS.md ] && [ ! -f "${home}/AGENTS.md" ]; then
    install -m 644 /opt/opencode/defaults/AGENTS.md "${home}/AGENTS.md"
fi
if [ ! -e "${home}/.config/opencode/skills/ui-ux-pro-max" ]; then
    install -d -m 755 "${home}/.config/opencode/skills"
    cp -a /opt/opencode/skills/ui-ux-pro-max "${home}/.config/opencode/skills/"
fi

# 旧配置含 Playwright MCP 时提示已移除
if grep -qs 'playwright' "${home}/.config/opencode/opencode.json"; then
    echo "提示: 现有 opencode.json 仍引用 playwright MCP，但镜像已移除 Playwright/Chromium，可删除该 mcp 配置项" >&2
fi

# 工作区自建并切换
install -d "${home}/workspace"
cd "${home}/workspace"

# WebDAV（rclone）：默认共享 workspace，密码优先 WEBDAV_PASSWORD，否则复用服务密码；WEBDAV_ENABLED=0 关闭
if [ "${WEBDAV_ENABLED:-1}" != "0" ]; then
    if ! command -v rclone >/dev/null 2>&1; then
        echo "错误: 镜像内缺少 rclone（需要 WebDAV 支持）。" >&2
        exit 1
    fi
    webdav_port="${WEBDAV_PORT:-4097}"
    webdav_root="${WEBDAV_ROOT:-${home}/workspace}"
    webdav_user="${WEBDAV_USER:-opencode}"
    if [ -n "${WEBDAV_PASSWORD:-}" ]; then
        webdav_password="${WEBDAV_PASSWORD}"
        webdav_password_source="环境变量 WEBDAV_PASSWORD"
    else
        webdav_password="${OPENCODE_PASSWORD}"
        webdav_password_source="复用 OpenCode 服务密码"
    fi
    install -d "${webdav_root}"
    echo "启动 WebDAV 服务 (rclone, 监听 0.0.0.0:${webdav_port}, 目录: ${webdav_root}, 用户: ${webdav_user})"
    echo "WebDAV 密码: 未在日志中显示（来源: ${webdav_password_source}）"
    rclone serve webdav "${webdav_root}" \
        --addr "0.0.0.0:${webdav_port}" \
        --user "${webdav_user}" \
        --pass "${webdav_password}" &
fi

echo "启动 OpenCode 共享服务 (foreground: serve --service, 监听 0.0.0.0:4096)"
echo "宿主机访问需用 -p 映射端口（如 -p 4096:4096），HTTP Basic 用户名固定 opencode"
# 日志不回显密码
echo "服务密码: 未在日志中显示（来源: ${password_source}）"
case "${password_source}" in
    环境变量*)
        echo "  如需确认，请查看你设置的 OPENCODE_PASSWORD / OPENCODE_SERVER_PASSWORD" ;;
    *)
        echo "  如需查看: cat ${password_file}" ;;
esac
echo "容器内 TUI / pair / api 会自动复用该服务（不再另起 49374 端口的后台实例）"
echo "需要远程配对时进入容器手动执行: opencode pair --remote --yes"
echo ""
exec opencode serve --service --hostname 0.0.0.0 --port 4096
