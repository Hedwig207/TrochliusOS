#!/usr/bin/env bash
# 后台构建启动器：由 build.ps1 -detach 通过常驻 wsl.exe 客户端调用。
# 常驻客户端存活期间 WSL2 VM 不会空闲回收，构建在前台完成并把输出写入日志。
set -euo pipefail

STAGE="${1:-all}"
shift || true

WORK_ROOT="${TROCHLIUS_WORK_ROOT:-$HOME/trochlius-work}"
mkdir -p "$WORK_ROOT"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/../.." && pwd)"

exec env TROCHLIUS_WORK_ROOT="$WORK_ROOT" \
  bash "$REPO/build/scripts/build.sh" "$STAGE" "$@" \
  > "$WORK_ROOT/log.txt" 2>&1