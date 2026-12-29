#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/common.sh"

# 阶段 99：开机校验（“简 · 捷 · 迅”）
# 依赖: 阶段 60 产出的 ISO；对成品做非破坏性校验，不重新生成镜像
#   - 引导结构: xorriso 核对 BIOS/UEFI 双引导关键文件齐备
#   - 内容完整性: 提取 ISO 内 airootfs.sfs 计算 sha512 并与 ISO 内声明比对
#   - initramfs 回归: 校验 live initramfs 含 isofs/squashfs/overlay/存储驱动
#     （阶段 60 曾因模块集缺失导致 QEMU 落入急救 shell，此步为防回归）

need_root

# ---- 定位 ISO ----------------------------------------------------------------
ISO_PATH="${1:-}"
if [[ -z "$ISO_PATH" ]]; then
  ISO_PATH="$(ls -1 "$ISO_OUT"/trochliusos-*.iso 2>/dev/null | head -n1 || true)"
fi
[[ -n "$ISO_PATH" && -f "$ISO_PATH" ]] || die "未找到 ISO（可用: $0 <iso路径>）"

V="${VERSION:-$(stat -c %Y "$ISO_PATH")}"
TMPDIR_OK="$(mktemp -d /tmp/trochlius-verify.XXXXXX)"
trap 'rm -rf "$TMPDIR_OK"' EXIT

FAIL=0
c() { # 断言: 描述 成功(1/0) 附加说明
  if [[ "$2" == 1 ]]; then ok "$1"; else err "$1"; [[ -n "${3:-}" ]] && echo "    -> $3"; FAIL=1; fi
}

info "阶段 99 校验 ISO: $ISO_PATH ($(du -h "$ISO_PATH" | cut -f1))"

# ---- 1. 引导结构 --------------------------------------------------------------
info "校验引导结构（xorriso）……"
# xorriso -find 输出的路径形如 '/arch/x86_64/airootfs.sfs'，统一去掉首尾单引号
LIST="$(xorriso -indev "$ISO_PATH" -find / -type f 2>/dev/null | tr -d "'")"
HAS() { grep -qx "$1" <<<"$LIST"; }
for f in /arch/x86_64/airootfs.sfs /arch/x86_64/airootfs.sha512 \
         /arch/boot/x86_64/vmlinuz-linux /arch/boot/x86_64/initramfs-linux.img; do
  HAS "$f" && c "结构: $f" 1 || c "结构: $f 缺失" 0
done
# uuid 标记（archiso 92 设备发现关键）
U=$(grep '\.uuid$' <<<"$LIST" | head -n1)
[[ -n "$U" ]] && c "结构: uuid 标记 $U" 1 || c "结构: /boot/*.uuid 缺失" 0
# efi.img 为目录型 El-Torito 引导镜像；grub.cfg 双引导配置
for f in /boot/grub/grub.cfg /efi.img; do
  HAS "$f" && c "结构: $f" 1 || c "结构: $f 缺失" 0
done
# boot.catalog 是 El-Torito 系统区条目，非普通文件，用 -ls 单独核验
xorriso -indev "$ISO_PATH" -ls / 2>/dev/null | grep -q "boot.catalog" \
  && c "结构: /boot.catalog（El-Torito 引导目录）" 1 \
  || c "结构: /boot.catalog（El-Torito 引导目录）缺失" 0

# ---- 2. 内容完整性（sfs 哈希）------------------------------------------------
info "提取 airootfs.sfs 与声明比对 sha512……"
xorriso -indev "$ISO_PATH" -osirrox on -extract /arch/x86_64/airootfs.sha512 "$TMPDIR_OK/airootfs.sha512" >/dev/null 2>&1
xorriso -indev "$ISO_PATH" -osirrox on -extract /arch/x86_64/airootfs.sfs "$TMPDIR_OK/airootfs.sfs" >/dev/null 2>&1
EXP=$(awk '{print $1}' "$TMPDIR_OK/airootfs.sha512" 2>/dev/null | head -n1)
HAS=$(sha512sum "$TMPDIR_OK/airootfs.sfs" | awk '{print $1}')
if [[ -n "$EXP" && "$HAS" == "$EXP" ]]; then
  c "完整性: airootfs.sfs sha512 一致 ($(du -h "$TMPDIR_OK/airootfs.sfs" | cut -f1))" 1
else
  c "完整性: airootfs.sfs sha512 不一致" 0 "期望=$EXP 实际=$HAS"
fi
rm -f "$TMPDIR_OK/airootfs.sfs"   # 释放临时空间

# ---- 3. initramfs 模块回归 ----------------------------------------------------
info "校验 live initramfs 关键模块……"
xorriso -indev "$ISO_PATH" -osirrox on -extract /arch/boot/x86_64/initramfs-linux.img \
  "$TMPDIR_OK/initramfs-linux.img" >/dev/null 2>&1
R="$ROOTFS"
mount --bind "$R" "$R" 2>/dev/null || true
mkdir -p "$R/mnt/isowork"
mount --bind "$TMPDIR_OK" "$R/mnt/isowork" 2>/dev/null || true
MODLST=""
if command -v lsinitcpio >/dev/null 2>&1; then
  MODLST="$(lsinitcpio -l "$TMPDIR_OK/initramfs-linux.img" 2>/dev/null)"
else
  MODLST="$(arch-chroot "$R" bash -lc "lsinitcpio -l /mnt/isowork/initramfs-linux.img" 2>/dev/null)"
fi
KEYS=(isofs squashfs overlay sr_mod loop nls_ucs2_utils)
for m in "${KEYS[@]}"; do
  grep -qE "/${m}(\.ko(\.zst)?|/)?" <<<"$MODLST" && c "initramfs 模块: $m" 1 || c "initramfs 模块: $m 缺失" 0
done
NKO=$(grep -cE '\.ko(\.zst)?$' <<<"$MODLST")
c "initramfs 模块数: $NKO (≥100 即全量收集有效)" "$([ "$NKO" -ge 100 ] && echo 1 || echo 0)" "当前=$NKO"
umount "$R/mnt/isowork" 2>/dev/null || true
umount "$R" 2>/dev/null || true

# ---- 汇总 --------------------------------------------------------------------
echo
if [[ "$FAIL" == 0 ]]; then
  ok "阶段 99 通过：$ISO_PATH 引导结构完整、内容哈希一致、initramfs 模块齐备"
  exit 0
else
  err "阶段 99 未通过，见上方失败项"
  exit 1
fi