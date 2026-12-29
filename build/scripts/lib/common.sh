#!/usr/bin/env bash
set -euo pipefail

# 仓库根目录与构建目录（可从任意位置调用）
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../../.." && pwd)"

# 构建工作区（默认 WSL 内部文件系统，可通过 TROCHLIUS_WORK_ROOT 覆盖）
WORK_ROOT="${TROCHLIUS_WORK_ROOT:-$HOME/trochlius-work}"
WORK_DIR="$WORK_ROOT/work"
CACHE_DIR="$WORK_ROOT/cache"
ROOTFS="$WORK_ROOT/rootfs"
ISO_OUT="$ROOT_DIR/out"
BOOTLOGO_DONE="$WORK_ROOT/.stage.done"

# 存档目录
mkdir -p "$WORK_DIR" "$CACHE_DIR" "$ISO_OUT"

# 终端颜色（无 tty 时降级为无色）
if [[ -t 1 ]]; then
  C_RED=$'\033[31m'; C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'
  C_CYAN=$'\033[36m'; C_DIM=$'\033[2m'; C_RESET=$'\033[0m'
else
  C_RED=""; C_GREEN=""; C_YELLOW=""; C_CYAN=""; C_DIM=""; C_RESET=""
fi

info() { printf '%s[i]%s %s\n' "$C_CYAN" "$C_RESET" "$*"; }
ok()   { printf '%s[+]%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
warn() { printf '%s[!]%s %s\n' "$C_YELLOW" "$C_RESET" "$*"; }
err()  { printf '%s[x]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
die()  { err "$*"; exit 1; }

need_root() {
  [[ $EUID -eq 0 ]] || die "本阶段需要 root 权限，请使用: wsl -u root -e bash ..."
}

is_stage_done() {
  local name="$1"
  grep -qx "$name" "$BOOTLOGO_DONE" 2>/dev/null
}

mark_stage_done() {
  local name="$1"
  echo "$name" >> "$BOOTLOGO_DONE" 2>/dev/null || touch "$BOOTLOGO_DONE"
  ok "$name 已标记完成"
}

run_chroot() {
  arch-chroot "$ROOTFS" "$@"
}

wait_network() {
  local tries=0
  until curl -fsSI --max-time 8 "$1" >/dev/null 2>&1; do
    tries=$((tries + 1))
    if (( tries >= 5 )); then
      die "无法访问 $1，请检查网络 / 换用 TROCHLIUS_MIRROR 镜像"
    fi
    warn "网络未就绪 (第 $tries 次重试)……"
    sleep 3
  done
}