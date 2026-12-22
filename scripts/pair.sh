#!/usr/bin/env bash
# 手动生成远程配对链接（一次性、5 分钟有效）
# 用法: ./scripts/pair.sh [容器名]（默认 opencode，或设置 OPENCODE_CONTAINER）
set -euo pipefail
cd "$(dirname "$0")/.."
container="${1:-${OPENCODE_CONTAINER:-opencode}}"
docker exec "${container}" opencode pair --remote --yes
