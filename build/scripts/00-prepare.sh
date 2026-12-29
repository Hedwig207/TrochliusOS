#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/common.sh"

# 阶段 00：初始化宿主构建环境（WSL / Linux 通用）

need_root

info "检查宿主构建工具链……"
if dpkg -s pacman >/dev/null 2>&1 && [[ "$(dpkg -s pacman 2>/dev/null | grep -c 'Chase Monsters')" -ge 1 ]]; then
  apt-get purge -y -qq pacman >/dev/null
fi

HOST_DEPS=(pacman-package-manager arch-install-scripts zstd wget curl
           squashfs-tools xorriso dosfstools mtools)

to_install=()
for p in "${HOST_DEPS[@]}"; do
  dpkg -s "$p" >/dev/null 2>&1 || to_install+=("$p")
done

if ((${#to_install[@]} > 0)); then
  info "安装缺失工具: ${to_install[*]}"
  apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${to_install[@]}"
fi

maybe_autoremove() {
  DEBIAN_FRONTEND=noninteractive apt-get autoremove -y -qq >/dev/null 2>&1 || true
}
maybe_autoremove

ok "宿主工具链就绪"
echo "  pacman              : $(pacman --version | head -1)"
echo "  arch-install-scripts: $(pacstrap -h 2>&1 | grep -m1 'usage' || echo present)"
echo "  zstd                : $(zstd --version | cut -d, -f1)"
echo "  xorriso             : $(xorriso --version | head -1)"
echo "  工作区              : $WORK_ROOT"