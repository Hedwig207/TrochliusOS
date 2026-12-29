#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/common.sh"

# TrochliusOS 构建总入口
# 用法: build.sh [阶段号|all] [--rebuild]
#   阶段号如: 00 10 20 ...  ; all 表示跑完整流水线
#   --rebuild  忽略已完成标记，强制执行

STAGE_REQUEST="${1:-all}"

declare -A STAGES=(
  [00]="00-prepare.sh   宿主机工具链"
  [10]="10-rootfs.sh    基础 rootfs (pacstrap)"
  [20]="20-configure.sh 基础系统配置"
  [30]="30-tune.sh      开机性能调优"
  [40]="40-desktop.sh   GNOME 桌面层"
  [50]="50-branding.sh  发行版品牌"
  [60]="60-installer.sh 可引导镜像 / ISO"
  [99]="99-verify.sh    开机校验"
)

run_stage() {
  local num="$1"
  local script desc
  script="${STAGES[$num]%% *}"
  desc="${STAGES[$num]#* }"
  if [[ " $* " != *" --rebuild "* ]] && is_stage_done "$num"; then
    info "阶段 $num ($desc) 已执行过，跳过（加 --rebuild 重跑）"
    return
  fi
  info "==== 阶段 $num: $desc ===="
  time bash "$ROOT_DIR/build/scripts/$script"
  mark_stage_done "$num"
  ok "阶段 $num 完成 ($desc)"
}

if [[ "$STAGE_REQUEST" == "all" ]]; then
  for num in 00 10 20 30 40 50 60 99; do
    run_stage "$num" "$@"
  done
elif [[ -n "${STAGES[$STAGE_REQUEST]:-}" ]]; then
  run_stage "$STAGE_REQUEST" "$@"
else
  die "未知阶段 [$STAGE_REQUEST]，可用: all 或 $(echo "${!STAGES[@]}" | tr ' ' ' ')"
fi