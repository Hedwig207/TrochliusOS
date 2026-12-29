#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/common.sh"

# 阶段 40：GNOME 桌面层（双 profile：desktop / minimal）
# 依赖: 阶段 10/20/30
#
# 环境变量:
#   TROCHLIUS_PROFILE=desktop|minimal  默认 desktop
#     desktop = 基础 + CLI 工具 + 轻量 GNOME（GDM 登录进图形界面）
#     minimal = 基础 + CLI 工具（纯命令行，multi-user.target）

need_root
[[ -d "$ROOTFS/var/lib/pacman/local" ]] || die "rootfs 不存在，请先构建阶段 10"

ARCH="x86_64"
MIRROR="${TROCHLIUS_MIRROR:-https://mirrors.tuna.tsinghua.edu.cn/archlinux}"
PROFILE="${TROCHLIUS_PROFILE:-desktop}"
USERNAME="${TROCHLIUS_USERNAME:-trochlius}"

case "$PROFILE" in
  desktop|minimal) ;;
  *) die "未知 profile [$PROFILE]，可用: desktop / minimal" ;;
esac

# 阶段 10 已安装基础包，此处补装 profile 追加包
# 两个 profile（minimal/desktop）共享 CLI 工具层 packages.minimal
MINIMAL_LIST="$ROOT_DIR/build/config/packages.minimal.$ARCH"
DESKTOP_LIST="$ROOT_DIR/build/config/packages.desktop.$ARCH"
[[ -s "$MINIMAL_LIST" ]] || die "缺少包列单: $MINIMAL_LIST"
if [[ "$PROFILE" == "desktop" ]]; then
  [[ -s "$DESKTOP_LIST" ]] || die "缺少包列单: $DESKTOP_LIST"
fi

read_pkg_list() {
  # 忽略 CRLF 行尾并过滤注释/空行
  local f="$1"
  grep -vE '^\s*(#|$)' "$f" | sed 's/\r$//'
}

readarray -t PKGS < <(read_pkg_list "$MINIMAL_LIST")
DESKTOP_PKGS=()
if [[ "$PROFILE" == "desktop" ]]; then
  readarray -t DESKTOP_PKGS < <(read_pkg_list "$DESKTOP_LIST")
  info "安装 desktop 追加包 (${#DESKTOP_PKGS[@]} 项) 与 CLI 工具 (${#PKGS[@]} 项)……"
else
  info "安装 minimal CLI 工具 (${#PKGS[@]} 项)，纯命令行模式……"
fi

# 生成本次构建专用的 pacman.conf（与阶段 10 保持一致，含 multilib Server）
sed -e "s|@ARCH@|$ARCH|g" \
    -e "s|@MIRROR@|$MIRROR|g" \
    "$ROOT_DIR/build/config/pacman.conf.in" > "$WORK_DIR/pacman.conf"

# 安装 CLI 工具（minimal/desktop 共有）
pacman --config "$WORK_DIR/pacman.conf" -r "$ROOTFS" \
  --cachedir "$ROOTFS/var/cache/pacman/pkg" \
  --noconfirm -S "${PKGS[@]}" || die "CLI 工具安装失败"

if [[ "$PROFILE" == "desktop" ]]; then
  # ---- 桌面层 ----------------------------------------------------------------
  pacman --config "$WORK_DIR/pacman.conf" -r "$ROOTFS" \
    --cachedir "$ROOTFS/var/cache/pacman/pkg" \
    --noconfirm -S "${DESKTOP_PKGS[@]}" || die "GNOME 桌面安装失败"

  # gdm 51.x 的 PAM 配置默认引用可选的 pam_oo7.so（由 oo7 包提供，本镜像不安装）。
  # 模块缺失时 PAM 会记录 "unable to dlopen" 类日志，认证栈被无意义行污染，
  # 因此统一移除这些无效引用，仅保留 pam_gnome_keyring 作为钥匙环集成。
  for f in gdm-password gdm-autologin gdm-fingerprint gdm-smartcard; do
    [[ -f "$ROOTFS/usr/lib/pam.d/$f" ]] && sed -i '/pam_oo7\.so/d' "$ROOTFS/usr/lib/pam.d/$f"
  done

  info "启用 gdm 并设置 graphical.target……"
  run_chroot systemctl -f enable gdm
  run_chroot systemctl set-default graphical.target

  # 桌面会话选择 GNOME（默认）
  mkdir -p "$ROOTFS/var/lib/AccountsService/users"
  cat > "$ROOTFS/var/lib/AccountsService/users/$USERNAME" <<EOF
[User]
Session=gnome
EOF

  # ---- Firefox：内存与首启优化 ---------------------------------------------------
  # live 镜像的 Firefox 走 llvmpipe 软件渲染（VMware 下 vmwgfx 被屏蔽），
  # 默认 8 个内容进程在 2G 内存的虚拟机里会直接吃满内存并触发 zram 抖动：
  #   dom.ipc.processCount=2        内容进程降到 2 个（每进程实测 100M+）
  #   gfx.webrender.software=true   跳过 GL 探测，直接走软件 WebRender，首屏更快
  #   datareporting/telemetry 关闭   去掉首启的遥测与隐私提示，减少一次页面加载
  #   intl.locale.requested=zh-CN    固定界面语言为简体中文（配合 firefox-i18n-zh-cn
  #                                  语言包；不设时 Firefox 会跟随 LANG 猜测，首启偶发回落英文）
  if [[ -d "$ROOTFS/usr/lib/firefox" ]]; then
    mkdir -p "$ROOTFS/usr/lib/firefox/defaults/pref"
    cat > "$ROOTFS/usr/lib/firefox/defaults/pref/10-trochlius.js" <<'EOF'
pref("dom.ipc.processCount", 2);
pref("gfx.webrender.software", true);
pref("browser.shell.checkDefaultBrowser", false);
pref("browser.startup.homepage_override.mstone", "ignore");
pref("datareporting.policy.dataSubmissionEnabled", false);
pref("toolkit.telemetry.enabled", false);
pref("intl.locale.requested", "zh-CN");
EOF
  fi

  # ---- 网络后端切换为 NetworkManager ------------------------------------------------
  # 阶段 20 为 minimal profile 配的是 systemd-networkd（纯 CLI 够用，但只有 DHCP、
  # 没有 Wi-Fi、也没有可供 GNOME「设置 → 网络」面板操作的对象）。desktop profile
  # 已显式安装 networkmanager，若不启用则等于白装：设置面板网络页空白、无线网卡
  # 无法连接。这里切换为 NM，并禁用 networkd——两者同时管理同一块网卡会互相
  # 抢链路状态（NM 会因 "device is managed by another service" 放弃接管）。
  # systemd-resolved 保持启用，NM 检测到 resolv.conf 指向 stub-resolv.conf 时会
  # 自动改用 resolved 作为 DNS 后端，不冲突。
  info "切换网络后端：systemd-networkd -> NetworkManager……"
  run_chroot systemctl -f disable systemd-networkd >/dev/null 2>&1 || true
  run_chroot systemctl -f disable systemd-networkd.socket >/dev/null 2>&1 || true
  run_chroot systemctl -f enable NetworkManager >/dev/null 2>&1 || true
  # NM 的 enable 会顺带挂上 NetworkManager-wait-online.service：该单元最多等 30s
  # 才判定联网完成，live 镜像没有必要为它推迟任何启动步骤，直接关掉
  run_chroot systemctl -f disable NetworkManager-wait-online >/dev/null 2>&1 || true
  # NM 默认自动创建「有线」连接（DHCP）；无线走默认的 wpa_supplicant 后端
  #（镜像已含 wpa_supplicant，无需 iwd），GNOME 面板可直接扫描并连接 Wi-Fi
  mkdir -p "$ROOTFS/etc/NetworkManager/conf.d"
  cat > "$ROOTFS/etc/NetworkManager/conf.d/10-trochlius.conf" <<'NMEOF'
[main]
# 交给 systemd-resolved 处理 DNS（resolv.conf 由 resolved 提供）
dns=systemd-resolved
# live 镜像不需要 NM 的连接编辑器等插件，keyfile 足够保存连接配置
plugins=keyfile

[connectivity]
# 关闭联网状态探测，避免每次联网都向外部 URL 发起请求（live 环境无意义且拖慢首连）
enabled=false
NMEOF
  # 阶段 20 写入的 networkd 配置文件（/etc/systemd/network/20-wired.network）保留，
  # 用户日后手动切回 networkd 时仍可直接使用
  # 启用桌面需要的常驻服务（蓝牙按需常驻，保持轻量）
  run_chroot systemctl -f enable bluetooth 2>/dev/null || true
  # avahi：geoclue 定位与 mDNS 设备发现的前置守护进程，缺失会导致每次开机报错。
  # 改为 socket 激活：只有真正有进程查询 mDNS 时才拉起守护进程，空闲时不占内存、
  # 也不参与开机关键路径（实测常驻 RSS 约 8M）。
  run_chroot systemctl -f disable avahi-daemon.service >/dev/null 2>&1 || true
  run_chroot systemctl -f enable avahi-daemon.socket >/dev/null 2>&1 || true
  # sshd：桌面/live 场景不需要常驻远程登录；改为默认不启动，
  # 需要时手动 systemctl start sshd 即可（sshd@.service 仍保留）。
  run_chroot systemctl -f disable sshd >/dev/null 2>&1 || true
  # systemd-homed：accounts-daemon 启动时会查询 org.freedesktop.home1，
  # 未启用 homed 会记录 "Could not activate remote peer ... unknown unit"；
  # 该守护进程属于 systemd 本体，不增加额外包体积
  run_chroot systemctl -f enable systemd-homed 2>/dev/null || true

  # ---- 可选组件占位单元 ----------------------------------------------------------
  # gsd 在关闭共享 / 屏幕阅读器 / USB 防护时会调用 systemctl --user stop 这些单元。
  # 对应软件包未随镜像提供（orca 37M、rygel 8M+、gnome-user-share 需 httpd），
  # 单元缺失会让 systemd 记录 "Failed to stop ...service" 报错。
  # 这里按上游定义放置最小单元：未安装对应软件时始终 inactive，日志干净；
  # 用户日后自行安装该软件，单元定义依然有效，不会破坏功能。
  mkdir -p "$ROOTFS/etc/systemd/user"

  # gnome-shell 的日历事件服务（gnome-shell-calendar-server）依赖 evolution-data-server，
  # 而 EDS 完整依赖链约 60M+，与轻量目标冲突，故不预装。此时 dbus 激活该服务会
  # 因缺少 libecal/libedataserver 直接退出，每次登录记录两条
  # "org.gnome.Shell.CalendarServer.service: Failed with result 'exit-code'"。
  # 移除激活文件后 shell 不再尝试拉起它，日期菜单的月历视图本身不受影响；
  # 用户日后安装 evolution-data-server 时，重新安装 gnome-shell 即可恢复该文件。
  rm -f "$ROOTFS/usr/share/dbus-1/services/org.gnome.Shell.CalendarServer.service"

  cat > "$ROOTFS/etc/systemd/user/orca.service" <<'EOF'
[Unit]
Description=Orca screen reader

[Service]
Type=simple
ExecStart=/usr/bin/orca
Restart=on-failure

[Install]
WantedBy=default.target
EOF
  cat > "$ROOTFS/etc/systemd/user/rygel.service" <<'EOF'
[Unit]
Description=Rygel DLNA/UPnP server

[Service]
Type=dbus
BusName=org.gnome.Rygel1
ExecStart=/usr/bin/rygel
Restart=on-failure

[Install]
WantedBy=default.target
EOF
  cat > "$ROOTFS/etc/systemd/user/gnome-user-share-webdav.service" <<'EOF'
[Unit]
Description=gnome-user-share WebDAV server

[Service]
Type=dbus
BusName=org.gnome.user-share.webdav
ExecStart=/usr/lib/gnome-user-share-webdav
Restart=on-failure
EOF

  # gsd-usb-protection 插件启动时必然查询 USBGuard，未安装 usbguard 时
  # 无论 usb-protection 设置如何都会记录 "Failed to fetch USBGuard parameters"；
  # 用条件单元让插件在 usbguard 缺席时不启动，安装后自动恢复。
  cat > "$ROOTFS/etc/systemd/user/org.gnome.SettingsDaemon.UsbProtection.service" <<'EOF'
[Unit]
Description=GNOME USB protection service
CollectMode=inactive-or-failed
RefuseManualStart=true
RefuseManualStop=true
ConditionPathExists=/usr/bin/usbguard

After=gnome-session-initialized.target
Requisite=org.gnome.SettingsDaemon.UsbProtection.target
PartOf=org.gnome.SettingsDaemon.UsbProtection.target
Before=org.gnome.SettingsDaemon.UsbProtection.target

[Service]
Slice=session.slice
Type=dbus
ExecStart=/usr/lib/gsd-usb-protection
Restart=on-failure
BusName=org.gnome.SettingsDaemon.UsbProtection
TimeoutStopSec=5
ExecStopPost=/usr/lib/gnome-session-ctl --exec-stop-check
EOF

  ok "GNOME 桌面层就绪（graphical.target）"
else
  # ---- 纯命令行 ----------------------------------------------------------------
  run_chroot systemctl set-default multi-user.target 2>/dev/null || true
  ok "纯命令行模式就绪（multi-user.target）"
fi

echo "  profile : $PROFILE"
echo "  默认 target: $(readlink "$ROOTFS/etc/systemd/system/default.target" 2>/dev/null | sed 's|.*/||' || echo unknown)"
echo "  追加包  : $(( ${#PKGS[@]} + ${#DESKTOP_PKGS[@]} )) 项"