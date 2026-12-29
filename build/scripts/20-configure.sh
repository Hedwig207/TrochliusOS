#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/common.sh"

# 阶段 20：基础系统配置（locale / 时区 / 主机名 / 用户 / 网络 / ssh）
# 依赖: 阶段 10

need_root
[[ -d "$ROOTFS/var/lib/pacman/local" ]] || die "rootfs 不存在，请先构建阶段 10"

HOSTNAME="${TROCHLIUS_HOSTNAME:-trochlius}"
TIMEZONE="${TROCHLIUS_TIMEZONE:-Asia/Shanghai}"
USERNAME="${TROCHLIUS_USERNAME:-trochlius}"
PASSWORD="${TROCHLIUS_PASSWORD:-trochlius}"

info "基础配置: hostname=$HOSTNAME tz=$TIMEZONE user=$USERNAME"

# ---- 身份信息 ---------------------------------------------------------------
echo "$HOSTNAME" > "$ROOTFS/etc/hostname"
cat > "$ROOTFS/etc/hosts" <<EOF
127.0.0.1   localhost
::1         localhost
127.0.1.1   $HOSTNAME.localdomain $HOSTNAME
EOF

# ---- locale（中文注释仅供阅读，locale 名必须按 glibc 规范）--------------------
# 系统默认语言取简体中文：/etc/locale.conf 是 systemd 的全局语言源，GDM greeter、
# 登录后的用户会话、控制台工具都从这里继承 LANG，因此只改这一处即可整体汉化。
# en_US.UTF-8 仍然生成，作为回退 locale（LANG 无效时 glibc 用它兜底）。
cat > "$ROOTFS/etc/locale.gen" <<'EOF'
en_US.UTF-8 UTF-8
zh_CN.UTF-8 UTF-8
EOF
cat > "$ROOTFS/etc/locale.conf" <<'EOF'
LANG=zh_CN.UTF-8
EOF
# 控制台字体：使用 terminus 等宽位图字体（ter-v16n），替代内核默认 VGA 字体
printf 'KEYMAP=us\nFONT=ter-v16n\n' > "$ROOTFS/etc/vconsole.conf"

# ---- 时区 ------------------------------------------------------------------
mkdir -p "$ROOTFS/usr/share/zoneinfo" 2>/dev/null || true
ln -sf "/usr/share/zoneinfo/$TIMEZONE" "$ROOTFS/etc/localtime"

# ---- pacman 镜像与配置进入系统 ------------------------------------------------
ARCH="x86_64"
MIRROR="${TROCHLIUS_MIRROR:-https://mirrors.tuna.tsinghua.edu.cn/archlinux}"
sed -e "s|@ARCH@|$ARCH|g" \
    -e "s|@MIRROR@|$MIRROR|g" \
    "$ROOT_DIR/build/config/pacman.conf.in" > "$ROOTFS/etc/pacman.conf"
sed -n '/^Server/p' "$ROOTFS/etc/pacman.conf" > "$ROOTFS/etc/pacman.d/mirrorlist"

# ---- 网络：systemd-networkd + resolved（简单 DHCP）-----------------------------
mkdir -p "$ROOTFS/etc/systemd/network"
cat > "$ROOTFS/etc/systemd/network/20-wired.network" <<'EOF'
[Match]
Type=ether

[Network]
DHCP=yes

[DHCPv4]
RouteMetric=100
EOF
ln -sf /run/systemd/resolve/stub-resolv.conf "$ROOTFS/etc/resolv.conf"

# ---- 用户与权限 ----------------------------------------------------------------
if ! run_chroot id -u "$USERNAME" >/dev/null 2>&1; then
  run_chroot useradd -m -G wheel -s /bin/bash "$USERNAME"
else
  info "用户 $USERNAME 已存在，跳过创建"
fi
echo "$USERNAME:$PASSWORD" | run_chroot chpasswd
# wheel 提权且无需 root 密码，符合“操作简单”
cat > "$ROOTFS/etc/sudoers.d/10-trochlius" <<EOF
%wheel ALL=(ALL:ALL) NOPASSWD: ALL
EOF
chmod 440 "$ROOTFS/etc/sudoers.d/10-trochlius"
# 锁定 root 密码，默认统一从普通用户 sudo（安装时可由用户自定义）
run_chroot passwd -l root

# ---- 时区时间同步 --------------------------------------------------------------
chroot_generic() { run_chroot systemctl -f enable "$1"; }
chroot_generic systemd-timesyncd
chroot_generic systemd-networkd
chroot_generic systemd-resolved

# ---- sshd（minimal/desktop 均保留，便于远程管理）--------------------------------
run_chroot systemctl -f enable sshd

# ---- 生成 locale 数据库 --------------------------------------------------------
arch-chroot "$ROOTFS" locale-gen

ok "基础系统配置完成"
echo "  用户   : $USERNAME（wheel 组，sudo 免密）"
echo "  时区   : $TIMEZONE"
echo "  网络   : systemd-networkd + resolved (DHCP)"
echo "  服务   : sshd / timesyncd / networkd / resolved 已启用"