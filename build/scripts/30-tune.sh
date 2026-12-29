#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/common.sh"

# 阶段 30：开机性能调优（"迅"）
# 依赖: 阶段 10/20; 在 rootfs 已 chroot 环境完整的前提下操作

need_root
[[ -d "$ROOTFS/etc/systemd/system" ]] || die "rootfs 不存在，请先构建阶段 10"

info "安装 zram-generator（内存压缩交换）……"
if ! pacman --config "$WORK_DIR/pacman.conf" -r "$ROOTFS" -Q zram-generator >/dev/null 2>&1; then
  pacman --config "$WORK_DIR/pacman.conf" -r "$ROOTFS" \
    --cachedir "$ROOTFS/var/cache/pacman/pkg" \
    --noconfirm -S zram-generator || die "zram-generator 安装失败"
fi

# ---- zram：内存压缩交换，消除磁盘 swap 慢且磨损 SSD ----------------------------
cat > "$ROOTFS/etc/systemd/zram-generator.conf" <<'EOF'
[zram0]
zram-size = min(ram / 2, 4096)
compression-algorithm = zstd
EOF

# ---- 服务剪裁：systemd 短超时，失败快速收敛 --------------------------------------
mkdir -p "$ROOTFS/etc/systemd/system.conf.d"
cat > "$ROOTFS/etc/systemd/system.conf.d/10-trochlius-speed.conf" <<'EOF'
[Manager]
DefaultTimeoutStartSec=10s
DefaultTimeoutStopSec=10s
EOF

# ---- journald 内存日志：开机写入更少、更迅 ----------------------------------------
mkdir -p "$ROOTFS/etc/systemd/journald.conf.d"
cat > "$ROOTFS/etc/systemd/journald.conf.d/10-trochlius-speed.conf" <<'EOF'
[Journal]
Storage=volatile
SystemMaxUse=32M
RuntimeMaxUse=32M
EOF

# ---- ldconfig：构建期固化缓存，启动期不再重建 -------------------------------------
# ldconfig.service 的唯一触发条件是 ConditionNeedsUpdate=|/etc：只有当 /etc 的时间戳比
# /usr 新时才执行。镜像里 /etc 与 /usr 本是同一批安装产物，正常不该触发；但 live 环境的
# overlay 首次挂载会刷新 /etc 目录时间戳，于是每次开机都跑一次全量 ldconfig——实测
# 11.8 秒，占整段开机时间的三分之一。构建期显式执行一次把 /etc/ld.so.cache 固化好，
# 再屏蔽该单元即可；日后 pacman 安装/升级包时会由它自带的钩子更新缓存，不受影响。
run_chroot ldconfig >/dev/null 2>&1 || true
ln -sf /dev/null "$ROOTFS/etc/systemd/system/ldconfig.service"

# ---- noatime：减少读操作写盘，SSD/硬盘都受益 -------------------------------------
# fstab 根分区 noatime(由阶段 60 安装器写入真实 fstab，此处落一个缺省模板)
cat > "$ROOTFS/etc/fstab" <<EOF
# /etc/fstab 由 TrochliusOS 安装器(阶段 60)生成真实条目
# 示例根分区条目（noatime 减少磁盘写放大）:
# /dev/rootpart / ext4 defaults,noatime 0 1
EOF

# ---- 内核参数：保留滚动日志 + nowatchdog（省掉看门狗线程开销）------------------------
# 不再使用 fbcon=nodefer：该参数会强制 fbcon 立即抢占控制台，导致 plymouth 无法接管
# 显示、品牌 splash 永远渲染不出来（此前「日志→GDM 黑屏」的根因）。去掉后 fbcon 会延迟
# 绑定，把显示权让给早期启动的 plymouth，由 splash 覆盖日志之后的等待空档。
mkdir -p "$ROOTFS/etc/kernel/cmdline.d"
# plymouth.ignore-serial-consoles：命令行里带了 console=ttyS0 时，plymouth 会把串口当成
# 主控制台而强制退化为文本 splash（画不出品牌图）。显式忽略串口后它才会选图形渲染器。
echo "splash plymouth.ignore-serial-consoles loglevel=6 systemd.show_status=1 nowatchdog vga=791 modprobe.blacklist=vmwgfx" > "$ROOTFS/etc/kernel/cmdline"
echo "splash plymouth.ignore-serial-consoles loglevel=6 systemd.show_status=1 nowatchdog vga=791 modprobe.blacklist=vmwgfx" > "$ROOTFS/etc/kernel/cmdline.d/10-trochlius.conf"

# ---- VMware 显示栈：屏蔽 vmwgfx，改用 simpledrm + 软光栅 --------------------------------
# 实测结论（QEMU -vga vmware 复现，与 VMware 关闭 3D 加速的现象一致）：
# vmwgfx 探针在拿到 pitchlock 能力位失败时返回 -38，但它在此之前已经调用
# drm_aperture_remove_conflicting_pci_framebuffers 把 simpledrm 的 simple-framebuffer
# 平台设备注销掉了；探针失败后没有任何路径能把它重建（运行时重绑 simpledrm、加载
# vga16fb/vesafb、chvt 切 VT 均验证无效），于是屏幕上永久停在 splash 最后一帧（灰底三点），
# 看起来像整机死机。
# 因此从启动阶段就不给 vmwgfx 机会：内核命令行 modprobe.blacklist=vmwgfx 覆盖自动加载，
# 这里再落一份 modprobe.d 供安装后的系统与手动 modprobe 使用。
# 代价：VMware 客户机不再走 SVGA 硬件加速，桌面改由 simpledrm + llvmpipe 软件渲染
# （配合上面的 LIBGL_ALWAYS_SOFTWARE 生成器）；换来的是任何 VMware 配置下都能进桌面。
cat > "$ROOTFS/etc/modprobe.d/trochlius-vmwgfx.conf" <<'EOF'
blacklist vmwgfx
EOF

# vga=791（1024x768x16）：BIOS 引导时 GRUB 用 gfxpayload=text 会把显示落到文本模式，
# 此时没有 linear framebuffer，simpledrm 无从注册。vga= 由内核引导 stub 请求 VGA BIOS
# 设置图形模式，SeaBIOS 随之提供 screen_info，simpledrm 才能建出 /dev/dri/card0。
# UEFI 引导下该参数被忽略，simpledrm 直接从 GOP framebuffer 获取原生分辨率，不受影响。
# ---- 虚拟化 GPU 兜底：VMware / VirtualBox 上强制软件光栅化 ------------------------------
# 屏蔽 vmwgfx 之后，VMware 客户机的 mesa 拿不到 SVGA 硬件上下文，只能走软件渲染。用 systemd
# 环境生成器按 DMI 识别虚拟化厂商，命中时给整个系统（含 GDM 与用户会话）注入
# LIBGL_ALWAYS_SOFTWARE=1，让 mesa 明确改走 llvmpipe，避免驱动探测反复重试；真实硬件不受影响。
mkdir -p "$ROOTFS/usr/lib/systemd/system-environment-generators"
cat > "$ROOTFS/usr/lib/systemd/system-environment-generators/40-trochlius-vm-gl" <<'EOF'
#!/bin/sh
dmi=/sys/class/dmi/id
vendor=$(cat "$dmi/sys_vendor" 2>/dev/null || true)
product=$(cat "$dmi/product_name" 2>/dev/null || true)
case "$vendor $product" in
  *VMware*|*VirtualBox*|*innotek*|*Parallels*)
    echo "LIBGL_ALWAYS_SOFTWARE=1"
    ;;
esac
exit 0
EOF
chmod 0755 "$ROOTFS/usr/lib/systemd/system-environment-generators/40-trochlius-vm-gl"

# ---- 无 DRM/KMS 设备时的兜底：释放 splash 并落到文本控制台 ------------------------------
# 上面的 vmwgfx 屏蔽已经把「VMware 卡死」这一类问题从根上掐掉了（simpledrm 稳定存在，
# /dev/dri/card0 一定有）。但仍存在真正没有任何 framebuffer 的场景（例如虚拟机禁用了全部
# 显示设备、或宿主侧 VGA 直通失败）：mutter 建立不了 KMS 输出，GDM 的 greeter 永远起不来；
# 而 splash 的退场是交给 GDM 执行的（`plymouth quit --retain-splash`），GDM 卡住就没人放行，
# 屏幕上于是永久停在「灰色背景 + 三个加载点」，看起来像整机死机。
# 这里在启动 30 秒后探测一次：有 /dev/dri 就完全放行（真实硬件与正常的虚拟化不受影响）；
# 没有则主动退出 splash，在 tty1 打印原因并拉起登录提示符，把「假死」变成可诊断的文本控制台。
cat > "$ROOTFS/usr/local/bin/trochlius-graphics-guard" <<'EOF'
#!/bin/sh
# 三个必须遵守的细节：
# 1) 不能用 `plymouth quit --retain-splash`：retain 会把「灰底三点」最后一帧留在屏幕上，
#    即使守卫执行了，画面看起来依旧是死机。必须用不带 retain 的 quit，让控制台回到文本模式。
# 2) 不能同步等待 `systemctl stop gdm`：gdm.service 带 Restart=always，无 GPU 时它会反复
#    重启，停止操作会卡到 90 秒超时，这期间 getty 根本起不来。先在 /run 落一个 drop-in 把
#    Restart 关掉，再用 --no-block 停止，避免守卫自己被拖住。
# 3) gdm.service 带 Conflicts=getty@tty1.service，所以必须先停 gdm，再拉 getty@tty1。
LOG=/run/trochlius-graphics-guard.log
exec >>"$LOG" 2>&1
echo "guard: 开始探测 /dev/dri"
for _ in 1 2 3 4 5 6 7 8 9 10; do
  if [ -e /dev/dri/card0 ]; then
    echo "guard: 检测到 DRM 设备，放行图形界面"
    exit 0
  fi
  sleep 1
done
echo "guard: 未检测到 /dev/dri，降级到文本控制台"
mkdir -p /run/systemd/system/gdm.service.d
printf '[Service]\nRestart=no\n' > /run/systemd/system/gdm.service.d/50-trochlius-guard.conf
systemctl daemon-reload
systemctl stop --no-block gdm.service
plymouth quit 2>/dev/null || plymouth --quit 2>/dev/null || true
sleep 2
systemctl start --no-block getty@tty1.service
chvt 1 2>/dev/null || true
sleep 1
{
  echo
  echo "TrochliusOS：未检测到可用的 DRM/KMS 显卡设备（/dev/dri 不存在），图形界面无法启动。"
  echo "常见原因：虚拟机没有提供任何 framebuffer（显示设备被禁用、或 VGA 直通失败），"
  echo "或 BIOS 引导时未能进入图形模式（缺少 vga=791）。"
  echo "VMware/VirtualBox：请在「设置 → 显示」中确认显示适配器已启用后重新启动。"
  echo "已切换到文本控制台，可直接登录后排查（journalctl -b | grep -Ei 'drm|simpledrm'）。"
  echo
} > /dev/tty1 2>/dev/null || true
echo "guard: 降级完成"
exit 0
EOF
chmod 0755 "$ROOTFS/usr/local/bin/trochlius-graphics-guard"
cat > "$ROOTFS/etc/systemd/system/trochlius-graphics-guard.service" <<'EOF'
[Unit]
Description=TrochliusOS graphics readiness guard

[Service]
Type=oneshot
ExecStart=/usr/local/bin/trochlius-graphics-guard
EOF
cat > "$ROOTFS/etc/systemd/system/trochlius-graphics-guard.timer" <<'EOF'
[Unit]
Description=TrochliusOS graphics readiness guard timer

[Timer]
OnBootSec=30s
AccuracySec=1s
Unit=trochlius-graphics-guard.service

[Install]
WantedBy=timers.target
EOF
run_chroot systemctl -f enable trochlius-graphics-guard.timer >/dev/null 2>&1 || true

# ---- 精简：移除构建期才需要的开发工具链，显著缩小镜像体积 ------------------------------
# 关键：base-devel 是一个"元包"，它依赖 gcc/make/gdb 等。必须先移除元包本身，
# 否则 gcc 等始终有 Required By，pacman 会拒绝删除（这就是上一版精简失效的原因）。
PACMAN_R="pacman --config $WORK_DIR/pacman.conf -r $ROOTFS"
if $PACMAN_R -Q base-devel >/dev/null 2>&1; then
  info "精简：移除 base-devel 元包及其依赖的工具链……"
  $PACMAN_R -Rns --noconfirm base-devel >/dev/null 2>&1 || true
fi
# 元包移除后仍可能残留（被其他包弱依赖），逐个兜底清理
for p in gcc gcc-ada gcc-fortran gcc-go gdb gdb-common guile make autoconf automake \
         bison flex m4 patch pkgconf texinfo libtool groff cvs subversion \
         gettext binutils git; do
  $PACMAN_R -Rns --noconfirm "$p" >/dev/null 2>&1 || true
done
# 内核头文件对运行无意义，移除
$PACMAN_R -Rns --noconfirm linux-headers >/dev/null 2>&1 || true
# 最后一轮：清理所有"无人需要"的孤儿包（autoconf 系列等连带产物）
mapfile -t ORPHANS < <($PACMAN_R -Qtdq 2>/dev/null || true)
if [[ ${#ORPHANS[@]} -gt 0 ]]; then
  info "精简：清理 ${#ORPHANS[@]} 个孤儿包……"
  $PACMAN_R -Rns --noconfirm "${ORPHANS[@]}" >/dev/null 2>&1 || true
fi
ok "开发工具链已精简"

# ---- 精简：linux-firmware 非必要子集 ------------------------------------------------
# linux-firmware 是一堆独立固件包的整体，live 环境只需"能点亮屏幕 + 能联网"。
# 保留：intel(iwlwifi/蓝牙)、amdgpu、i915、xe、brcm、rtw88/89、cirrus 等主流有线/无线/显示；
# 移除：nvidia 专有 GPU、mediatek/ath11k/ath12k/ath10k 等小众无线、dpaa2 等嵌入式网卡。
# 这些固件对普通 PC 无用，却占据约 200 MB 不可压缩体积（"简"）。
FW_DIR="$ROOTFS/usr/lib/firmware"
if [[ -d "$FW_DIR" ]]; then
  FW_DROP=(nvidia mediatek ath11k ath12k ath10k dpaa2 ti-connectivity cxgb4 cypress qca \
           mwl8k mw60xx liquidio netronome qed qla2xxx bfa isci)
  local_freed=0
  for d in "${FW_DROP[@]}"; do
    [[ -d "$FW_DIR/$d" ]] || continue
    sz=$(du -sm "$FW_DIR/$d" | cut -f1)
    rm -rf "$FW_DIR/$d"
    local_freed=$((local_freed + sz))
  done
  # 同时清理被丢弃驱动的独立固件文件（不同包把它们放在 firmware 根目录）
  find "$FW_DIR" -maxdepth 1 -type f \( -name 'nvidia*' -o -name 'tegra*' \
    -o -name 'ath10k*' -o -name 'ath11k*' -o -name 'ath12k*' \) -delete 2>/dev/null || true
  info "精简：linux-firmware 裁掉约 ${local_freed} MB 非必要固件"
fi

# ---- 精简：语言包（只保留中英文，其余删除）--------------------------------------------
# /usr/share/locale 约 360 MB，其中绝大多数语言对目标用户无意义，且压缩率低。
LOC_DIR="$ROOTFS/usr/share/locale"
if [[ -d "$LOC_DIR" ]]; then
  loc_freed=0
  for d in "$LOC_DIR"/*; do
    [[ -d "$d" ]] || continue
    base=$(basename "$d")
    case "$base" in
      en*|zh_CN|zh_TW|zh_HK|C|POSIX|locale-archive*) continue ;;
    esac
    sz=$(du -sm "$d" | cut -f1)
    rm -rf "$d"
    loc_freed=$((loc_freed + sz))
  done
  info "精简：语言包裁掉约 ${loc_freed} MB（保留 en/zh_CN/zh_TW）"
fi

# ---- 精简：ibus emoji 搜索词典 -------------------------------------------------------
# ibus-ui-emojier 的 emoji 搜索会按当前语言加载 emoji-<lang>.dict；上游共 169 个，
# 每个约 0.85 MB，合计约 145 MB。只保留英文与中文，其余对目标用户无意义
# （切到其他语言时 emoji 搜索退化为无结果，不影响任何输入功能）。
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

# ---- 音频：关闭 libcamera 监视器（消除开机 SPA 加载报错）----------------------------
# Arch 的 pipewire 包并未提供 /usr/lib/spa-0.2/libcamera/libspa-libcamera.so，
# 但 wireplumber 默认档案仍要求 hardware.video-capture，于是每次登录都会打印
# "SPA handle 'api.libcamera.enum.manager' could not be loaded"。
# 在 main 档案中把 monitor.libcamera 特性置为 disabled：UVC 摄像头仍由 v4l2
# 监视器接管，功能无损，日志变干净。
mkdir -p "$ROOTFS/etc/wireplumber/wireplumber.conf.d"
cat > "$ROOTFS/etc/wireplumber/wireplumber.conf.d/60-trochlius-no-libcamera.conf" <<'EOF'
wireplumber.profiles = {
  main = {
    monitor.libcamera = disabled
  }
}
EOF

# ---- sysctl：调度与内存时段参数 ----------------------------------------------------
cat > "$ROOTFS/etc/sysctl.d/10-trochlius-speed.conf" <<'EOF'
# 内存：zram 压缩交换优先，少用磁盘交换
vm.swappiness = 10
vm.vfs_cache_pressure = 50
# 看门狗在启动期关闭（cmdline nowatchdog 已关内核层）
kernel.nmi_watchdog = 0
EOF

# ---- 剪裁启动默认 target 钩子：跳过 network-online 等待 -------------------------------
# 保留基础的本地引导链；如后续需要网络就绪等待可还原
# （systemd-networkd-wait-online 未启用，开机不等待网络）

ok "阶段 30 性能调优完成"
echo "  zram  : zstd 压缩 / min(ram/2, 4096)M"
echo "  日志  : journald volatile (内存)"
echo "  fstab : noatime 模板就绪"
echo "  内核  : loglevel=6 + nowatchdog（滚动日志 + 关看门狗）"
echo "  精简  : 开发工具链 / linux-headers 已移除"