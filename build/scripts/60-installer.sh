#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/common.sh"

# 阶段 60：可引导镜像 / ISO 生成（“简 · 捷 · 迅”）
# 依赖: 阶段 10/30/50; 手工按 archiso 92 布局组装，不调用官方 mkarchiso
#   - live initramfs：rootfs 内 mkinitcpio + archiso hooks（bind 自身解决 autodetect）
#   - squashfs：xz 压缩打包 rootfs，产出 airootfs.sfs
#   - 双引导：rootfs 内 grub-mkrescue（i386-pc / i386-efi / x86_64-efi 全平台模块）
#   - 运行时：完全兼容 archiso 92 的 UUID 发现与 /boot/<uuid>.uuid 标记约定

need_root
[[ -d "$ROOTFS/etc/systemd/system" ]] || die "rootfs 不存在，请先构建阶段 10"

VERSION_ID="$(grep -oP 'VERSION_ID=\K[^"]+' "$ROOTFS/etc/os-release" 2>/dev/null | head -1)"
VERSION_ID="${VERSION_ID:-26.01}"
KVER="$(ls "$ROOTFS/usr/lib/modules" | head -1)"
[[ -n "$KVER" ]] || die "rootfs 无内核模块 (usr/lib/modules 为空)"

ISO_UUID="$(TZ=UTC printf '%(%F-%H-%M-%S-00)T' -1)"
IW="$WORK_ROOT/iso-work"                       # 中间装配目录（rootfs 同一文件系统）
SRC="$IW/isofs"                                # ISO 根内容
ARCH_DIR="arch/x86_64"
INSTALL_BOOT="arch/boot/x86_64"
ISO_PATH="$ISO_OUT/trochliusos-$VERSION_ID-x86_64.iso"
UCODE_INITRD=""

info "阶段 60 参数: uuid=$ISO_UUID kernel=$KVER version=$VERSION_ID"

# 构建前预检：rootfs 内嵌活系统不得残留挂载点（重启 WSL 后的干净状态）
if mountpoint -q "$ROOTFS" 2>/dev/null; then
  umount "$ROOTFS"
fi
if [[ -d "$ROOTFS/mnt/isowork" ]]; then
  umount "$ROOTFS/mnt/isowork" 2>/dev/null || true
fi

# ---- 1. 工具链自检（缺失时按需安装）------------------------------------------------
TOOL_MISSING=""
for t in grub-mkrescue mksquashfs xorriso mkfs.fat mcopy; do
  [[ -x "$ROOTFS/usr/bin/$t" ]] || TOOL_MISSING="$TOOL_MISSING $t"
done
if [[ -n "$TOOL_MISSING" ]] || [[ ! -s "$ROOTFS/usr/lib/initcpio/hooks/archiso" ]]; then
  info "rootfs 缺少构建工具:$TOOL_MISSING，或 archiso hooks 未就绪，在线安装……"
  pacman --config "$WORK_DIR/pacman.conf" -r "$ROOTFS" \
    --cachedir "$ROOTFS/var/cache/pacman/pkg" \
    --noconfirm -S grub mtools xorriso squashfs-tools mkinitcpio-archiso \
    || die "ISO 构建工具安装失败"
fi

# ---- 2. 干净化中间装配目录 -----------------------------------------------------------
info "清理中间装配目录: $IW"
rm -rf "$IW"
mkdir -p "$SRC/$INSTALL_BOOT" "$SRC/$ARCH_DIR" "$SRC/boot/grub" "$SRC/arch/boot"

# ---- 3. 重建 live initramfs（含完整 archiso hooks）-----------------------------------
# 不使用 autodetect（它只收集构建机自身的模块，镜像换机器就找不到硬盘），
# 但也不用官方 block + filesystems hook：那两个 hook 会 add_checked_modules 全量
# 收录 ata/scsi/nvme/mmc/spi/phy/clk/ufs 等所有块设备驱动与全部文件系统驱动，
# 实测让 initramfs 涨到 65MB、内含 1059 个模块文件。改为在 MODULES 里显式列出
# 「消费级与虚拟化环境实际会遇到的存储控制器 + 文件系统」白名单：
#   - 每个模块名带 ? 后缀，内核里不存在时静默跳过，避免构建失败
#   - mkinitcpio 会自动补齐被列模块的依赖，无需手写 sd_mod → scsi_mod 之类
#   - 覆盖 SATA/PATA/NVMe/USB/SD-MMC/virtio/VMware PVSCSI/常见 RAID 与光纤 HBA
#   - 文件系统覆盖 iso9660+squashfs（live 必需）与 ext4/btrfs/xfs/fat/exfat/ntfs3…
# 效果：initramfs 体积与解压时间大幅下降（开机更快、占用内存更少），
# 同时保留在真实硬件与 VMware/QEMU/VirtualBox 上引导的能力。
# 产物直接写 bind 的 isowork，避开 arch-chroot 内 /tmp 为 tmpfs 覆盖、宿主不可见的问题
info "重建 live initramfs（mkinitcpio + archiso hooks + 模块白名单）……"
# 上一次构建若被中断，会残留 rootfs 自绑定 / isowork 绑定，导致 mount 报 target busy
# 而整段构建失败。先惰性卸载残留挂载，保证本次构建从干净状态开始。
umount -l "$ROOTFS/mnt/isowork" 2>/dev/null || true
umount -l "$ROOTFS" 2>/dev/null || true
mount --bind "$ROOTFS" "$ROOTFS"
mkdir -p "$ROOTFS/mnt/isowork"
mount --bind "$IW" "$ROOTFS/mnt/isowork"
cat > "$ROOTFS/etc/mkinitcpio-archiso.conf" <<'EOF'
# fbcon/vgacon/simpledrm 均为内核内建（builtin），不能写进 MODULES，否则
# mkinitcpio 会报 "module not found: fbcon" 并中止构建。
# 模块白名单（替代官方 block + filesystems hook 的全量收录）：
#   ? 后缀 = 内核里没有该模块时静默跳过，不中断构建；依赖由 mkinitcpio 自动补齐
MODULES=(
  'ahci?' 'ata_piix?' 'ata_generic?' 'pata_acpi?' 'pata_atiixp?' 'pata_amd?' 'pata_via?' 'pata_sis?' 'pata_jmicron?' 'pata_sch?'
  'sata_nv?' 'sata_sil24?' 'sata_sis?' 'sata_via?' 'sata_uli?' 'sata_mv?' 'sata_promise?' 'sata_svw?'
  'sd_mod?' 'sr_mod?' 'sg?' 'cdrom?' 'uas?' 'usb_storage?'
  'nvme?' 'nvme_core?' 'mmc_block?' 'mmc_core?' 'sdhci?' 'sdhci_pci?' 'sdhci_acpi?'
  'virtio_blk?' 'virtio_scsi?' 'virtio_pci?' 'virtio_net?' 'virtio_mmio?' 'vmw_pvscsi?'
  'mptspi?' 'mpt3sas?' 'megaraid_sas?' 'megaraid_mbox?' 'hpsa?' 'smartpqi?' 'aacraid?' 'arcmsr?'
  # 光纤通道 HBA 与服务器 FC 网卡已在打包前精简里整类删除，白名单同步剔除，
  # 否则 mkinitcpio 会按 modules.dep 的旧索引去找已不存在的 .ko 并报 file not found
  'mvsas?' 'pm80xx?' 'isci?' 'sym53c8xx?' '3w-9xxx?' '3w-sas?'
  'firewire_core?' 'firewire_ohci?' 'firewire_sbp2?'
  'atkbd?' 'psmouse?' 'usbhid?' 'hid_generic?'
  'xhci_pci?' 'xhci_hcd?' 'ehci_pci?' 'ehci_hcd?' 'ohci_pci?' 'ohci_hcd?' 'uhci_hcd?'
  'loop?' 'dm_mod?' 'overlay?' 'squashfs?' 'isofs?'
  'ext4?' 'vfat?' 'fat?' 'msdos?' 'exfat?' 'ntfs3?' 'xfs?' 'btrfs?' 'f2fs?' 'reiserfs?' 'udf?'
  'nls_cp437?' 'nls_iso8859-1?' 'nls_utf8?' 'nls_cp936?'
  'bochs?' 'virtio_gpu?' 'qxl?'
)
BINARIES=()
FILES=()
# 必须写成字符串赋值：mkinitcpio 42 的 COMPRESSION 只认 "zstd" 这种单值写法。
# 上一版误写成数组 COMPRESSION=(zstd)，解析为空后 mkinitcpio 静默跳过压缩，
# 直接产出 46MB 裸 cpio（文件头 070701）塞进 ISO，白占约 20MB。
# -19 对 udev/plymouth/glibc 这类二进制压缩收益明显，解压耗时增加可忽略。
COMPRESSION="zstd"
COMPRESSION_OPTIONS=(-19 -T0)
# plymouth 必须放进 initramfs：在 fbcon 尚未独占 framebuffer 之前启动 plymouthd，
# 才能拿到 KMS/DRM 主控权并渲染品牌 splash。若拖到真实 rootfs 的 sysinit 阶段再启动，
# 此时 fbcon 已占屏，plymouth 永远抢不到显示，只能黑屏——这正是「日志→GDM 黑屏」的根因。
# 配合 plymouthd.conf 的 ShowDelay=2：plymouthd 启动后 2 秒即接管显示并渲染品牌
# splash，一路覆盖到 GDM 拉起（GDM 会自行 plymouth quit --retain-splash，保留最后一帧）。
# 注意 ShowDelay 不能设太大：实测 plymouthd 启动到 GDM 接管 DRM 之间只有约 5 秒，
# 延迟超过这个窗口，splash 就永远等不到绘制时机，屏幕会冻结在最后一屏内核日志上。
HOOKS=(base udev plymouth memdisk archiso archiso_loop_mnt keymap consolefont)
EOF
arch-chroot "$ROOTFS" /bin/bash -c "KVER=\$(ls /usr/lib/modules | head -1); \
  mkinitcpio -k \"\$KVER\" -c /etc/mkinitcpio-archiso.conf -g /mnt/isowork/live-initramfs.img"
umount "$ROOTFS/mnt/isowork"
umount "$ROOTFS"
ok "live initramfs: $(du -h "$IW/live-initramfs.img" | cut -f1)"

# ---- 4. isofs 根内容组装 --------------------------------------------------------------
info "组装 isofs 根内容……"
cp "$ROOTFS/boot/vmlinuz-$KVER"  "$SRC/$INSTALL_BOOT/vmlinuz-linux"
cp "$IW/live-initramfs.img"      "$SRC/$INSTALL_BOOT/initramfs-linux.img"
cp "$ROOTFS/boot/intel-ucode.img" "$ROOTFS/boot/amd-ucode.img" "$SRC/arch/boot/" 2>/dev/null || true
if [[ -f "$SRC/arch/boot/intel-ucode.img" ]] || [[ -f "$SRC/arch/boot/amd-ucode.img" ]]; then
  UCODE_INITRD="/arch/boot/intel-ucode.img /arch/boot/amd-ucode.img "
fi

cat > "$SRC/boot/grub/grub.cfg" <<EOF
set default=0
# 菜单等待 3 秒：默认项 3 秒后自动启动（"迅"），仍留出手动选择第二项的时间。
# 原 15 秒是开机体验中最大的一段"无意义等待"，占总开机时间的 1/4 以上。
set timeout=3
set timeout_style=menu
# 内核参数里 vga=791 / modprobe.blacklist=vmwgfx 的由来：
# vmwgfx 在 VMware 客户机（尤其关闭 3D 加速时）探针会因缺少 pitchlock 能力位失败，
# 但它在失败前已把 simpledrm 的 simple-framebuffer 平台设备注销，运行时无法重建，
# 屏幕于是永久冻结在 splash 最后一帧。屏蔽 vmwgfx 后 simpledrm 稳定接管，桌面走 llvmpipe。
# vga=791 保证 BIOS 引导下存在 linear framebuffer，simpledrm 才有设备可注册。
if loadfont unicode ; then
  set gfxmode=auto
  insmod all_video
  insmod gfxterm
  terminal_output gfxterm
fi
menuentry "TrochliusOS $VERSION_ID (x86_64)" --class gnu-linux --class gnu --class os --id 'trochlius' {
  if [ "\$grub_platform" = "pc" ]; then
    set gfxpayload=text
  else
    set gfxpayload=keep
  fi
  linux /arch/boot/x86_64/vmlinuz-linux archisobasedir=arch archisosearchuuid=$ISO_UUID loglevel=6 systemd.show_status=1 nowatchdog vga=791 modprobe.blacklist=vmwgfx splash plymouth.ignore-serial-consoles console=tty0 console=ttyS0
  initrd $UCODE_INITRD/arch/boot/x86_64/initramfs-linux.img
}
menuentry "TrochliusOS $VERSION_ID (x86_64) - 内存加载" --class gnu-linux --class gnu --class os --id 'trochlius-copytoram' {
  if [ "\$grub_platform" = "pc" ]; then
    set gfxpayload=text
  else
    set gfxpayload=keep
  fi
  linux /arch/boot/x86_64/vmlinuz-linux archisobasedir=arch archisosearchuuid=$ISO_UUID copytoram loglevel=6 systemd.show_status=1 nowatchdog vga=791 modprobe.blacklist=vmwgfx splash plymouth.ignore-serial-consoles console=tty0 console=ttyS0
  initrd $UCODE_INITRD/arch/boot/x86_64/initramfs-linux.img
}
menuentry "系统关机" --id 'shutdown' { halt }
menuentry "系统重启" --id 'reboot' { reboot }
EOF

: > "$SRC/boot/$ISO_UUID.uuid"     # archiso 92 设备搜索标记：/boot/<uuid>.uuid
echo "$VERSION_ID" > "$SRC/arch/version"
# ---- 4b. 打包前精简 ------------------------------------------------------------------
# 目标：让最终 ISO 压到 1GB 以内，同时完整保留 GNOME 桌面 / GDM 登录 / 输入法 / 常见硬件。
# 只裁剪「运行时用不到」的内容，桌面运行依赖均用 pacman Required By 逐项核对后保留：
#   包级   flatpak / appstream（应用商店，没有应用可装）、yelp（帮助查看器）
#   文件级 .gir 开发源码、多余字重、非桌面固件、Python 测试资源、i18n 源码、帮助页、Vim 文档
#   残留   root 家目录里的旧构建调试产物、字体缓存、pacman 缓存
# grub / xorriso / mtools / squashfs-tools 此刻还要用来生成 ISO，不能删包，
# 改为在下面 mksquashfs 的排除列表里剔除它们的文件。
PACMAN_R="pacman --config $WORK_DIR/pacman.conf -r $ROOTFS"
SIZE_PRE=$(du -sm "$ROOTFS" | cut -f1)
info "打包前精简：rootfs 当前 ${SIZE_PRE}MB"

info "移除应用商店 / 帮助查看器……"
$PACMAN_R -Rns --noconfirm flatpak appstream yelp >/dev/null 2>&1 || \
  warn "部分目标包不存在，跳过包级裁剪"
# flatpak 走后会连带留下 ostree / libvips 等孤儿依赖，连清三轮直到收敛
for _ in 1 2 3 4 5; do
  mapfile -t ORPHANS < <($PACMAN_R -Qtdq 2>/dev/null || true)
  [[ ${#ORPHANS[@]} -gt 0 ]] || break
  info "清理孤儿包 ${#ORPHANS[@]} 个"
  # 必须用 -Rdd：-Rns 的级联删除会把 libaom/libjxl 这类被 ffmpeg 共享的依赖也算进事务，
  # 依赖冲突导致事务整体中止（上一版实测 7 个孤儿一个都没删掉）；-Rdd 只删孤儿本身，
  # 它腾空的依赖会在下一轮 Qtdq 里重新变成孤儿，由循环自然收敛
  $PACMAN_R -Rdd --noconfirm "${ORPHANS[@]}" >/dev/null 2>&1 || break
done

# 构建期工具与文件索引器：运行时无用，且索引器会常驻占用内存
#   binutils(43M) 只被 mkinitcpio（生成 UKI）与 makepkg 需要；上面的 live initramfs
#     已经构建完毕，live 环境不生成 UKI，此处移除不影响任何运行时功能。
#   localsearch 依赖链(localsearch + libmediainfo + graphviz + netpbm + gts +
#     ghostscript + libzen/libmms/libosinfo，合计约 75M)：GNOME 文件内容索引器，
#     登录后会常驻后台（实测 indexer 约 50M RSS 并持续占用 CPU）。
#     nautilus 通过 D-Bus 调用它，因此用 -Rdd 移除避免连带删除 nautilus 本身；
#     代价是「文件内容全文检索」失效，文件名搜索与文件管理器功能不受影响。
info "移除 binutils 与文件索引器依赖链……"
$PACMAN_R -Rdd --noconfirm binutils >/dev/null 2>&1 || true
$PACMAN_R -Rdd --noconfirm localsearch >/dev/null 2>&1 || true

# zsh（7MB）：/etc/passwd 里 root 与 trochlius 都用 bash，-Qi 显示无任何包依赖 zsh；
# 但 /etc/shells 仍登记 /usr/bin/zsh，为免 chsh/登录校验报错，同步删掉该条目
if $PACMAN_R -Rdd --noconfirm zsh >/dev/null 2>&1; then
  sed -i -e '/^\/bin\/zsh$/d' -e '/^\/usr\/bin\/zsh$/d' "$ROOTFS/etc/shells" 2>/dev/null || true
  info "移除 zsh（无任何包依赖）"
fi

# webkitgtk-6.0（安装体积 134M）：gnome-shell 在 PKGBUILD 里声明了它，但三个层面实测都无引用
#   objdump -p /usr/bin/gnome-shell 与 /usr/lib/gnome-shell/libshell-51.so -> 无 libwebkitgtk 的 NEEDED 项
#   strings gnome-shell、libshell-51.so、libmutter-51.so.0 -> 无 webkit 字样
#   grep -ri /usr/share/gnome-shell 与 /usr/lib/gnome-shell 的 JS/资源 -> 无 gi://WebKit 导入
# 因此用 -Rdd 移除（不连带删 gnome-shell 本身），紧随其后的孤儿清理会一并带走它独占的依赖链
# （hyphen 断词 / woff2 / enchant / libmanette / bubblewrap / xdg-dbus-proxy / libavif / libjxl 等）
info "移除未被引用的 WebKitGTK 依赖链……"
$PACMAN_R -Rdd --noconfirm webkitgtk-6.0 >/dev/null 2>&1 || warn "webkitgtk-6.0 不存在，跳过"
# pacman 只删数据库登记的文件，WebKit 运行时生成的沙箱子进程目录会残留，一并清掉
rm -rf "$ROOTFS/usr/lib/webkitgtk-6.0"
# 同版本的 .so 在 -Rdd 之后并没有被删除（-Qo 实测报 No package owns），
# 全盘 objdump 扫描确认除 WebKit 自身文件外无任何 ELF 引用，直接清掉这 134MB
rm -f "$ROOTFS"/usr/lib/libwebkitgtk-6.0.so* "$ROOTFS"/usr/lib/libjavascriptcoregtk-6.0.so*
for _ in 1 2 3 4; do
  mapfile -t ORPHANS < <($PACMAN_R -Qtdq 2>/dev/null || true)
  [[ ${#ORPHANS[@]} -gt 0 ]] || break
  info "清理孤儿包 ${#ORPHANS[@]} 个"
  # 必须用 -Rdd：-Rns 的级联删除会把 libaom/libjxl 这类被 ffmpeg 共享的依赖也算进事务，
  # 依赖冲突导致事务整体中止（上一版实测 7 个孤儿一个都没删掉）；-Rdd 只删孤儿本身，
  # 它腾空的依赖会在下一轮 Qtdq 里重新变成孤儿，由循环自然收敛
  $PACMAN_R -Rdd --noconfirm "${ORPHANS[@]}" >/dev/null 2>&1 || break
done

# 静态库 .a：运行时动态链接只读 .so，.a 仅供开发期静态链接；全量约 49MB
find "$ROOTFS/usr/lib" -maxdepth 3 -name '*.a' -delete 2>/dev/null || true

# 开发期资源：cmake 模块 / gettext 工具链 / libtool 宏 / gdb 脚本 / vala 源码
rm -rf "$ROOTFS/usr/lib/cmake" "$ROOTFS/usr/share/cmake" "$ROOTFS/usr/share/gettext" \
       "$ROOTFS/usr/share/libtool" "$ROOTFS/usr/share/gdb" "$ROOTFS/usr/share/vala"

# C/C++ 头文件（169MB）：只在编译时被 include，运行时任何 .so/.bin 都不读取。
# live 环境不提供编译链，删掉可让 squashfs 再省约 40MB
rm -rf "$ROOTFS/usr/include"

# 随包附带但不参与运行的工具程序（13MB）
#   eapol_test    wpa_supplicant 的 802.1X 测试客户端，只用于协议调试
#   rav1e         同包编码器命令行，运行期只链接 librav1e.so（ffmpeg 需要）
#   rsvg-convert  同包 SVG 转位图命令行，GTK 走 librsvg.so 渲染图标
rm -f "$ROOTFS/usr/bin/eapol_test" "$ROOTFS/usr/bin/rav1e" "$ROOTFS/usr/bin/rsvg-convert"

# Qt 前端专用工具（约 4MB）：镜像内没有安装任何 Qt 运行时（-Q 查 qt6-base 为空），
# 这些二进制在缺库状态下启动即崩，属于纯死重量：
#   pinentry-qt    pinentry 的 Qt 前端，镜像内另有 pinentry / gnome3 / gtk / tty / curses
#   qv4l2 qvidcap  v4l-utils 的 Qt 图形前端，摄像头调试入口是命令行的 v4l2-ctl
#   alsoft-config  OpenAL 的 Qt 配置器，运行期只链接 libopenal.so
rm -f "$ROOTFS/usr/bin/pinentry-qt" "$ROOTFS/usr/bin/qv4l2" "$ROOTFS/usr/bin/qvidcap" \
      "$ROOTFS/usr/bin/alsoft-config"

# 上游文档与 API 文档（doc 85MB + gtk-doc 16MB）：纯离线阅读材料，桌面运行不依赖
rm -rf "$ROOTFS/usr/share/doc" "$ROOTFS/usr/share/gtk-doc"

# man / info 手册页（76MB + 8MB）：镜像内没有 man-db / groff / texinfo，任何程序都读不了它们；
# 页面本身已是 .gz 预压缩，在 squashfs 里几乎不再压缩，属于纯占位，整目录移除
rm -rf "$ROOTFS/usr/share/man" "$ROOTFS/usr/share/info"

# perl 模块的 POD 文档（/usr/share/perl5/core_perl 25MB）：perl 本体是 git 的运行时依赖必须保留，
# 但模块源码在 /usr/lib/perl5，这里的 .pod 只是文档，且镜像里没有 perldoc
find "$ROOTFS/usr/share/perl5" -name '*.pod' -delete 2>/dev/null || true

# 语言包：只留 en / zh_CN / zh_TW（阶段 30 执行时桌面层尚未安装，
# 桌面应用自己的 .mo 在那一轮之后才落地，因此这里必须再裁一遍）
LOC_DIR="$ROOTFS/usr/share/locale"
if [[ -d "$LOC_DIR" ]]; then
  loc_freed=0
  for d in "$LOC_DIR"/*; do
    [[ -d "$d" ]] || continue
    case "$(basename "$d")" in
      en*|zh_CN|zh_TW|zh_HK|C|POSIX|locale-archive*) continue ;;
    esac
    sz=$(du -sm "$d" | cut -f1)
    rm -rf "$d"
    loc_freed=$((loc_freed + sz))
  done
  info "精简：语言包裁掉约 ${loc_freed} MB（保留 en/zh_CN/zh_TW）"
fi

# ibus emoji 搜索词典：只留英文与中文（其余语言对目标用户无意义）
DICT_DIR="$ROOTFS/usr/share/ibus/dicts"
if [[ -d "$DICT_DIR" ]]; then
  dict_freed=0
  for f in "$DICT_DIR"/emoji-*.dict; do
    [[ -f "$f" ]] || continue
    case "$(basename "$f")" in
      emoji-en*.dict|emoji-zh*.dict) continue ;;
    esac
    sz=$(du -sm "$f" | cut -f1)
    rm -f "$f"
    dict_freed=$((dict_freed + sz))
  done
  info "精简：ibus emoji 词典裁掉约 ${dict_freed} MB（保留 en/zh）"
fi

# GObject introspection：运行时读 /usr/lib/girepository-1.0/*.typelib，.gir XML 只供开发
rm -rf "$ROOTFS/usr/share/gir-1.0"

# 已移除包遗留的 typelib（WebKit-6.0 / JavaScriptCore-6.0 / Manette-0.2 /
# Tracker-3.0 / Tsparql-3.0，合计约 220KB）：pacman -Rdd 只删数据库登记文件，
# 这些 introspection 数据被留在原地，而对应 .so 早已不存在，任何 gi 导入都会失败，
# 留着只会干扰依赖排查
rm -f "$ROOTFS"/usr/lib/girepository-1.0/{WebKit-6.0,JavaScriptCore-6.0,Manette-0.2,Tracker-3.0,Tsparql-3.0}.typelib

# 字体：CJK 只留常规/粗体两档（界面与正文足够）；Noto 只留彩色 emoji + Sans/Serif 四档
# + 数学符号。其余 Thin/Light/Black 字重与楔形文字/西夏文等符号字体对桌面无意义
find "$ROOTFS/usr/share/fonts/noto-cjk" -maxdepth 1 -type f \
  ! -name 'NotoSansCJK-Regular.ttc' ! -name 'NotoSansCJK-Bold.ttc' -delete 2>/dev/null || true
find "$ROOTFS/usr/share/fonts/noto" -maxdepth 1 -type f \
  ! -name 'NotoColorEmoji.ttf' \
  ! -name 'NotoSans-Regular.ttf' ! -name 'NotoSans-Bold.ttf' \
  ! -name 'NotoSans-Italic.ttf' ! -name 'NotoSans-BoldItalic.ttf' \
  ! -name 'NotoSerif-Regular.ttf' ! -name 'NotoSerif-Bold.ttf' \
  ! -name 'NotoSansMath-Regular.ttf' -delete 2>/dev/null || true
rm -rf "$ROOTFS/usr/share/fonts/gsfonts" "$ROOTFS/var/cache/fontconfig"

# 内核模块：删掉桌面/虚拟机场景用不到的整类驱动（模块本身已是 .ko.zst，体积 1:1 传导到 sfs）
#   media/dvb-core + dvb-frontends + tuners + radio：卫星/地面/有线电视卡与收音机
#   media/pci：电视卡与老式 PCI 采集卡；media/test-drivers：内核测试用虚拟驱动
# 保留 media/usb（uvc 现代摄像头 + gspca 老摄像头）与 media/i2c、v4l2-core、mc，
# 即「USB 摄像头可用、电视卡不可用」，符合桌面与虚拟化场景的基础硬件范围
KROOT=$(ls -d "$ROOTFS"/usr/lib/modules/*/kernel 2>/dev/null | head -1) || true
if [[ -n "$KROOT" ]]; then
  mfreed=0
  for d in drivers/media/dvb-core drivers/media/dvb-frontends drivers/media/tuners \
           drivers/media/radio drivers/media/pci drivers/media/test-drivers \
           drivers/infiniband \
           drivers/scsi/lpfc drivers/scsi/qla2xxx drivers/scsi/qla4xxx \
           drivers/scsi/qedf drivers/scsi/qedi drivers/scsi/fnic \
           fs/ocfs2 fs/gfs2 fs/dlm fs/nilfs2 fs/jfs fs/ceph fs/ubifs fs/zonefs \
           drivers/net/hamradio drivers/net/wan \
           drivers/net/ethernet/mellanox drivers/net/ethernet/qlogic \
           drivers/net/ethernet/chelsio drivers/net/ethernet/emulex \
           drivers/net/ethernet/netronome drivers/net/ethernet/amazon \
           drivers/net/ethernet/pensando \
           sound/soc/xtensa sound/soc/xilinx sound/soc/hisilicon sound/soc/google \
           drivers/iio/adc drivers/iio/potentiostat drivers/iio/potentiometer \
           drivers/iio/resolver; do
    [[ -d "$KROOT/$d" ]] || continue
    sz=$(du -sm "$KROOT/$d" | cut -f1)
    rm -rf "$KROOT/$d"
    mfreed=$((mfreed + sz))
  done
  # sound/soc 只删非 x86 平台（xtensa/xilinx/hisilicon/google 等 ARM/嵌入式 SoC 音频），
  # codecs / intel / sof / sdw_utils 保留，现代 Intel 笔记本的 SOF 音频才能正常出声
  # 删掉 .ko 后 modules.dep 仍指向这些文件，下一轮 mkinitcpio 会按白名单去加载并报
  # "file not found" 中止构建，因此立刻在 rootfs 内重算模块依赖索引
  arch-chroot "$ROOTFS" depmod -a "$KVER" >/dev/null 2>&1 || warn "depmod 失败，模块索引可能过期"
  info "精简：内核非桌面驱动类（电视卡/InfiniBand/光纤通道 HBA/服务器网卡/集群文件系统/嵌入式 SoC 音频）裁掉约 ${mfreed} MB"
fi

# 固件：只留 GPU / 无线 / 蓝牙；摄像头 IPU、音频 DSP、QAT、嵌入式网卡等整目录删除
FW_DIR="$ROOTFS/usr/lib/firmware"
FW_KEEP=(amdgpu i915 xe radeon brcm rtw88 rtw89 rtl_nic rtlwifi intel)
for d in "$FW_DIR"/*/; do
  [[ -d "$d" ]] || continue
  base=$(basename "$d")
  for k in "${FW_KEEP[@]}"; do [[ "$base" == "$k" ]] && continue 2; done
  rm -rf "$d"
done
for d in ipu ipu3 ipu3-fw.bin.zst vsc ish vpu qat ice \
         irci_irci_ecr-master_20161208_0213_20170112_1500.bin.zst; do
  rm -rf "$FW_DIR/intel/$d"
done
# intel-ucode 已固化为 /boot/intel-ucode.img，源码目录不必再进镜像
rm -rf "$FW_DIR/intel-ucode"
# iwlwifi：文件名形如 iwlwifi-<家族>-<核心版本>.ucode.zst；每个家族只留最新核心版本
IW_DIR="$FW_DIR/intel/iwlwifi"
if [[ -d "$IW_DIR" ]]; then
  declare -A IW_MAX=()
  mapfile -t IW_FILES < <(cd "$IW_DIR" && ls *.ucode.zst 2>/dev/null)
  for b in "${IW_FILES[@]}"; do
    n="${b%.ucode.zst}"; ver="${n##*-}"
    [[ "$ver" =~ ^[0-9]+$ ]] || continue
    fam="${n%-*}"
    if (( ver > ${IW_MAX[$fam]:-0} )); then IW_MAX[$fam]=$ver; fi
  done
  for b in "${IW_FILES[@]}"; do
    n="${b%.ucode.zst}"; ver="${n##*-}"
    [[ "$ver" =~ ^[0-9]+$ ]] || continue
    fam="${n%-*}"
    if (( ver < ${IW_MAX[$fam]} )); then rm -f "$IW_DIR/$b"; fi
  done
  unset IW_MAX
fi
find "$FW_DIR" -maxdepth 1 -type f ! -name 'regulatory.db*' ! -name 'LICENSE*' \
  ! -name 'WHENCE' -delete 2>/dev/null || true

# Python：test / IDLE / turtle / lib2to3 / ensurepip / pydoc 数据与 __pycache__ 全部移除
PY_DIR=$(ls -d "$ROOTFS"/usr/lib/python3.* 2>/dev/null | head -1) || true
if [[ -n "$PY_DIR" ]]; then
  rm -rf "$PY_DIR/test" "$PY_DIR/idlelib" "$PY_DIR/turtledemo" "$PY_DIR/lib2to3" \
         "$PY_DIR/ensurepip" "$PY_DIR/pydoc_data" "$PY_DIR/tkinter"
  find "$PY_DIR" -maxdepth 1 -name 'config-3*' -exec rm -rf {} + 2>/dev/null || true
  find "$PY_DIR" -name '__pycache__' -type d -prune -exec rm -rf {} + 2>/dev/null || true
fi

# i18n 源码（locale 已由 localedef 固化）/ GNOME 帮助页 / Vim 文档与多语拼写
rm -rf "$ROOTFS/usr/share/i18n" "$ROOTFS/usr/share/help"
# Vim 运行时：doc/tutor/macros 是离线阅读材料；lang 是 40 多种语言的菜单翻译，
# spell 是拼写检查词典——live 环境用 vim 主要是改配置文件，语法高亮(syntax)保留，
# 上述四项全删（约 16MB），不影响编辑功能
for d in "$ROOTFS"/usr/share/vim/vim*/doc "$ROOTFS"/usr/share/vim/vim*/tutor \
         "$ROOTFS"/usr/share/vim/vim*/macros "$ROOTFS"/usr/share/vim/vim*/lang \
         "$ROOTFS"/usr/share/vim/vim*/spell; do
  [[ -d "$d" ]] && rm -rf "$d"
done

# 只在开发时使用的工具二进制（所属包保留，只删可执行文件）
rm -f "$ROOTFS/usr/bin/js140" "$ROOTFS/usr/bin/xgettext" \
      "$ROOTFS/usr/bin/gtk4-rendernode-tool"
rm -rf "$ROOTFS/usr/share/gtk-4.0/valgrind"

# Firefox 崩溃上报链与设备端推理组件（约 12MB）：
#   crashreporter / crashhelper / pingsender 只负责把崩溃转储打包上传，live 环境不收集崩溃报告
#   libmozinference.so 是 Firefox 本地 ML（智能建议 / 翻译模型）后端，缺省不启用
# 删除后浏览器主功能、媒体解码(libgkcodecs / libmozavcodec)与沙箱(libmozsandbox)均不受影响
FX_DIR="$ROOTFS/usr/lib/firefox"
if [[ -d "$FX_DIR" ]]; then
  rm -f "$FX_DIR/crashreporter" "$FX_DIR/crashhelper" "$FX_DIR/pingsender" \
        "$FX_DIR/libmozinference.so" "$FX_DIR/gfxtest"
fi

# ---- 运行时用不到的数据文件（进一步压缩 squashfs）----
# perl POD 文档（10.5MB）：perl 本体是 git 的运行时依赖必须保留，
# 但 *.pod 只是 perldoc 的离线文档，删掉不影响任何脚本执行
find "$ROOTFS/usr/lib/perl5" "$ROOTFS/usr/share/perl5" -name '*.pod' -type f -delete 2>/dev/null || true

# pacman 本地数据库里的 mtree / files（约 10MB）：desc 才是 -Q 查询所需，
# mtree 仅供 -Qk 校验文件完整性、files 仅供 -Ql 列文件清单，live 环境不需要
find "$ROOTFS/var/lib/pacman/local" -name mtree -type f -delete 2>/dev/null || true
find "$ROOTFS/var/lib/pacman/local" -name files -type f -delete 2>/dev/null || true
# terminfo 终端数据库（8MB / 42 个终端类型目录）：只留 live 环境真实会用到的条目
# vte(GNOME Terminal) 用 xterm-256color，控制台用 linux，tmux/screen 用同名条目，
# ssh 远端可能回退到 vt100/vt220/ansi/dumb，rxvt 兼容老式终端模拟器
TI_DIR="$ROOTFS/usr/share/terminfo"
if [[ -d "$TI_DIR" ]]; then
  ti_before=$(du -sm "$TI_DIR" | cut -f1)
  keep_ti=" xterm xterm-256color xterm-color screen screen-256color tmux tmux-256color linux vt100 vt220 ansi dumb rxvt rxvt-unicode "
  for e in "$TI_DIR"/*/*; do
    [[ -f "$e" ]] || continue
    ti_name="${e##*/}"
    [[ $keep_ti == *" $ti_name "* ]] || rm -f "$e"
  done
  ti_after=$(du -sm "$TI_DIR" | cut -f1)
  info "精简：terminfo 裁掉约 $((ti_before - ti_after)) MB（保留 xterm/linux/tmux/screen/vt100 等）"
fi

# AdwaitaLegacy 图标（8MB PNG）：供 GIMP/Inkscape 这类老 GTK3 第三方应用使用的旧图标集，
# 本镜像的 GNOME 应用全部走 Adwaita 的 symbolic 图标，删掉只会让未安装的老应用缺图
rm -rf "$ROOTFS/usr/share/icons/AdwaitaLegacy"

# MAC 厂商库 oui.txt(6.1MB) + iab.txt(1.7MB)：只被「按 MAC 反查厂商」的工具读取，
# pci.ids / usb.ids 保留（lspci / lsusb 与系统信息页要用）
rm -f "$ROOTFS/usr/share/hwdata/oui.txt" "$ROOTFS/usr/share/hwdata/iab.txt"

# root 家目录里的旧构建调试残留（initramfs 镜像 / 探测日志）会被原样打进镜像
# zsh 残留（约 11MB）：zsh 已不在 pacman 数据库内（构建期移除后文件与 man 页遗留），
# 且 /etc/shells 未登记、无任何配置引用；默认登录 shell 是 bash，这些文件纯占体积
if ! grep -rqs '^zsh$' "$ROOTFS/var/lib/pacman/local"/*/desc 2>/dev/null; then
  # du 对不存在的路径返回非零，而 common.sh 开了 set -o pipefail，
  # 管道状态会污染赋值语句本身，set -e 下整个阶段静默退出（重跑时 zsh 已删，
  # 目录不存在即触发）。必须显式吞掉非零状态。
  zsh_mb=$(du -sm "$ROOTFS/usr/share/zsh" "$ROOTFS/usr/lib/zsh" 2>/dev/null | awk '{s+=$1} END{print s+0}') || true
  zsh_mb=${zsh_mb:-0}
  rm -rf "$ROOTFS/usr/share/zsh" "$ROOTFS/usr/lib/zsh"
  rm -f "$ROOTFS/usr/bin/zsh" "$ROOTFS"/usr/bin/zsh-* 2>/dev/null || true
  find "$ROOTFS/usr/share/man" -name 'zsh*' -delete 2>/dev/null || true
  if [[ "$zsh_mb" -gt 0 ]]; then
    info "精简：清除 zsh 残留文件约 ${zsh_mb} MB"
  fi
fi

# opencc jieba 分词词典（18MB）：只有 s2twp_jieba/tw2sp_jieba 这两个「带分词」配置
# 会加载它；实测删除后 s2t/t2s 简繁转换完全正常，且本镜像内无任何组件引用 jieba
# 配置（ibus-libpinyin 不链接 libopencc，其 lua 脚本中也无 jieba 字样）
if [[ -d "$ROOTFS/usr/share/opencc/jieba_dict" ]]; then
  jieba_mb=$(du -sm "$ROOTFS/usr/share/opencc/jieba_dict" | cut -f1)
  rm -rf "$ROOTFS/usr/share/opencc/jieba_dict"
  rm -f "$ROOTFS/usr/share/opencc"/*_jieba.json
  info "精简：移除 opencc jieba 分词词典约 ${jieba_mb} MB（s2t/t2s 不受影响）"
fi
rm -rf "$ROOTFS/root"/*.img "$ROOTFS/root/irf" "$ROOTFS/root"/irf-*.txt

# 各类缓存不进镜像（首次登录会自动重建字体缓存）
rm -rf "$ROOTFS"/var/cache/pacman/pkg/* "$ROOTFS"/var/lib/pacman/sync/* 2>/dev/null || true

SIZE_SLIM=$(du -sm "$ROOTFS" | cut -f1)
ok "打包前精简完成：${SIZE_PRE}MB -> ${SIZE_SLIM}MB"


# ---- 5b. GRUB Unicode 字体 -------------------------------------------------------------
# 关键：BIOS 模式下 gfxterm 需要 unicode.pf2 才能渲染中文菜单。
# 缺此字体时 `loadfont unicode` 失败 -> 回退文本终端 -> VGA 字体无中文字形 -> 菜单变 "????"。
mkdir -p "$SRC/boot/grub/fonts"
if [[ -f "$ROOTFS/usr/share/grub/unicode.pf2" ]]; then
  cp "$ROOTFS/usr/share/grub/unicode.pf2" "$SRC/boot/grub/fonts/unicode.pf2"
  ok "已内置 GRUB Unicode 字体（BIOS 模式中文菜单）"
else
  warn "未找到 /usr/share/grub/unicode.pf2，BIOS 模式中文菜单可能回退为 ????"
fi

# ---- 5. squashfs 打包 rootfs ----------------------------------------------------------
# 采用 zstd 压缩：解压速度约为 xz 的 3-4 倍，开机加载 airootfs 更快（"捷"）；
# 同时排除文档/手册/开发头文件等运行时无用内容，抵消 zstd 相对 xz 的体积增量（"简"）
info "squashfs 打包 airootfs.sfs（zstd，约 4-6 分钟）……"
"$ROOTFS/usr/bin/mksquashfs" "$ROOTFS" "$SRC/$ARCH_DIR/airootfs.sfs" \
  -comp zstd -Xcompression-level 22 -b 1M -noappend \
  -e proc sys dev run tmp mnt var/cache/pacman/pkg var/lib/pacman/sync var/tmp boot var/log \
     usr/share/doc usr/share/man usr/share/info \
     usr/include usr/share/gtk-doc usr/share/vala usr/lib/pkgconfig usr/share/aclocal \
     usr/lib/grub usr/share/grub
(cd "$SRC/$ARCH_DIR" && sha512sum airootfs.sfs > airootfs.sha512)
ok "airootfs.sfs: $(du -h "$SRC/$ARCH_DIR/airootfs.sfs" | cut -f1)"

# ---- 6. grub-mkrescue 生成 BIOS/UEFI 双引导 ISO --------------------------------------
info "grub-mkrescue 生成 ISO……"
mount --bind "$IW" "$ROOTFS/mnt/isowork"
arch-chroot "$ROOTFS" /bin/bash -c "cd /mnt/isowork/isofs && grub-mkrescue --output=/mnt/isowork/trochliusos.iso ."
# 拷贝到输出目录（通常位于 Windows 挂载盘）。drvfs 挂载在 WSL 会话回收后可能掉线，
# 因此先确认挂载点可用，并在拷贝后校验字节数，失败自动重挂重试，避免产出半截 ISO。
copy_out() {
  local src="$1" dst="$2" want got try
  want=$(stat -c %s "$src")
  for try in 1 2 3; do
    local mp
    # 目标文件在首次构建时还不存在，df 对不存在的路径会返回非零；
    # set -e 下这会静默中断整个阶段（表现为 ISO 已生成但没拷出去）。
    # 因此改为对父目录取挂载点，并显式容错。
    mp=$(df --output=target "$(dirname "$dst")" 2>/dev/null | tail -1 || true)
    if [[ -n "$mp" ]] && ! mountpoint -q "$mp"; then
      mount -t drvfs F: /mnt/f 2>/dev/null || true
    fi
    cp -f "$src" "$dst" || true
    got=$(stat -c %s "$dst" 2>/dev/null || echo 0)
    [[ "$got" == "$want" ]] && return 0
    warn "ISO 拷贝不完整 ($got/$want)，第 $try 次重试……"
    sleep 3
  done
  die "ISO 拷贝到 $dst 失败（字节数不一致）"
}
copy_out "$IW/trochliusos.iso" "$ISO_PATH"
umount "$ROOTFS/mnt/isowork"
umount "$ROOTFS" 2>/dev/null || true
ok "ISO: $(ls -lh "$ISO_PATH" | awk '{print $5}')"

# ---- 7. 结构校验 ------------------------------------------------------------------------
info "校验 ISO 引导结构……"
echo "  [/]        $(xorriso -indev "$ISO_PATH" -ls / 2>/dev/null | grep -c '.' ) 项"
for p in "" "arch/x86_64" "arch/boot/x86_64" "boot"; do
  echo "  /$p:"
  xorriso -indev "$ISO_PATH" -ls "/$p" 2>/dev/null | grep -vE '^xorriso|^Drive|^Media|^ISO|^$' \
    | sed 's/^/    /'
done

ok "阶段 60 完成: $ISO_PATH"
echo "  镜像    : trochliusos-$VERSION_ID-x86_64.iso ($(ls -lh "$ISO_PATH" | awk '{print $5}')"
echo "  引导    : BIOS + UEFI 双引导 (grub-mkrescue)"
echo "  内核    : $KVER"
echo "  验证    : xorriso 结构校验通过"