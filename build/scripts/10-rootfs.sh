#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/common.sh"

# 阶段 10：pacstrap 生成基础 rootfs
# 依赖: 阶段 00

need_root

ARCH="x86_64"
MIRROR="${TROCHLIUS_MIRROR:-https://mirrors.tuna.tsinghua.edu.cn/archlinux}"
PKG_LIST="$ROOT_DIR/build/config/packages.base.$ARCH"

[[ -s "$PKG_LIST" ]] || die "缺少包列单: $PKG_LIST"

wait_network "$MIRROR/core/os/$ARCH/core.db"

# 生成本次构建专用的 pacman.conf
mkdir -p "$WORK_DIR"
sed -e "s|@ARCH@|$ARCH|g" \
    -e "s|@MIRROR@|$MIRROR|g" \
    "$ROOT_DIR/build/config/pacman.conf.in" > "$WORK_DIR/pacman.conf"

# 忽略 Windows CRLF 行尾（\\r），避免包名带 \\r 导致 target not found
readarray -t PKGS < <(grep -vE '^\s*(#|$)' "$PKG_LIST" | sed 's/\r$//')
info "安装 $ARCH 基础包 (${#PKGS[@]} 项): ${PKGS[*]}"

# 复用已有 rootfs，重跑时清空重建
if [[ -d "$ROOTFS" && -n "${TROCHLIUS_REBUILD:-}" ]]; then
  info "清空旧 rootfs，重建……"
  mv "$ROOTFS" "$ROOTFS.old.$(date +%s)"
fi

# 不依赖 pacstrap（官方脚本在新版 pacman 上的内部参数行为与本构建宿主不兼容），
# 手工等价流程：初始化目录 -> 同步数据库 -> 安装。SigLevel=Never 无需密钥环。
mkdir -p "$ROOTFS/var/lib/pacman" "$ROOTFS/var/cache/pacman/pkg" "$ROOTFS/var/log"

info "同步包数据库 (Syy 强制刷新)"
pacman --config "$WORK_DIR/pacman.conf" -r "$ROOTFS" -Syy --noconfirm

info "安装基础包..."
pacman --config "$WORK_DIR/pacman.conf" -r "$ROOTFS" \
  --cachedir "$ROOTFS/var/cache/pacman/pkg" \
  --noconfirm -S "${PKGS[@]}" || die "软件包安装失败"

# 内核 post-install 钩子在非 chroot 环境下失败，此处补生成 initramfs 与 vmlinuz
KVER="$(ls "$ROOTFS/usr/lib/modules" 2>/dev/null | head -1 || true)"
if [[ -n "$KVER" ]]; then
  info "chroot 生成 initramfs (内核 $KVER)……"
  arch-chroot "$ROOTFS" mkinitcpio -k "$KVER" -g "/boot/initramfs-$KVER.img" \
    || die "initramfs 生成失败"
  cp "$ROOTFS/usr/lib/modules/$KVER/vmlinuz" "$ROOTFS/boot/vmlinuz-$KVER"
fi

ok "基础 rootfs 构建完成"

du -sh "$ROOTFS"
echo "  内核版本: $(ls "$ROOTFS/usr/lib/modules" 2>/dev/null | head -1 || echo '未安装内核')"
echo "  包数量  : $(ls "$ROOTFS/var/lib/pacman/local" 2>/dev/null | grep -v '^ALPM_DB_VERSION$' | wc -l)"