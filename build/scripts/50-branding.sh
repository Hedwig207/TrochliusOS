#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/common.sh"

# 阶段 50：发行版品牌包装（“简 · 捷 · 迅”）
# 依赖: 阶段 20/40
#   - 无条件：os-release / lsb-release / issue / motd
#   - desktop profile（检测到 gdm）：GNOME 默认壁纸 + gsettings 主题

need_root
[[ -d "$ROOTFS/etc/systemd/system" ]] || die "rootfs 不存在，请先构建阶段 10"

VERSION_ID="26.01"

# ---- 发行版身份：/etc/os-release 覆盖 Arch 默认 ------------------------------------
# OS_RELEASE_PRETTY 可变：在 ARCH 基础上声明 TrochliusOS 衍生身份
cat > "$ROOTFS/etc/os-release" <<EOF
NAME="TrochliusOS"
PRETTY_NAME="TrochliusOS $VERSION_ID"
ID=trochlius
ID_LIKE=arch
BUILD_ID=rolling
VERSION_ID=$VERSION_ID
VERSION_CODENAME=jiejie-xun
ANSI_COLOR="38;2;64;158;255"
HOME_URL="https://trochlius.example.org/"
DOCUMENTATION_URL="https://trochlius.example.org/wiki/"
SUPPORT_URL="https://trochlius.example.org/support/"
BUG_REPORT_URL="https://trochlius.example.org/issues/"
LOGO=trochlius-os
EOF

# LSB 兼容层
cat > "$ROOTFS/etc/lsb-release" <<EOF
LSB_VERSION=$VERSION_ID
DISTRIB_ID=TrochliusOS
DISTRIB_RELEASE=$VERSION_ID
DISTRIB_CODENAME=jiejie-xun
DISTRIB_DESCRIPTION="TrochliusOS $VERSION_ID (简 · 捷 · 迅)"
EOF

# 注意：TTY 使用 Terminus 位图字体，不含 CJK 字形，含中文会渲染成方块，故此处只用 ASCII
cat > "$ROOTFS/etc/issue" <<EOF
TrochliusOS $VERSION_ID (Simple / Fast / Swift) \n \l

EOF

# MOTD：仅在交互式登录时展示，简洁一句话即可
# 终端虽已按 locale.conf 切到 UTF-8，但 TTY 字体是 Terminus 位图（无 CJK 字形），
# 中文会渲染成方块，因此 MOTD 保持 ASCII；中文标语只出现在图形界面
# （GDM 登录页 / plymouth 启动画面 / 系统「关于」面板）
cat > "$ROOTFS/etc/motd" <<EOF

TrochliusOS $VERSION_ID - Simple / Fast / Swift
Chinese UI and Pinyin input are preconfigured.
Docs: https://trochlius.example.org/wiki/

EOF

# accounts-daemon 启动时会尝试打开 /etc/tcb（TCB 密码存储目录），目录不存在即打印
# "Unable to open /etc/tcb"；预建空目录即可消除该噪声，无需任何额外包
mkdir -p "$ROOTFS/etc/tcb"

# ---- 发行版 Logo（自有品牌图形，os-release LOGO 与 GDM 登录界面共用）----------------
info "生成 TrochliusOS 品牌 Logo……"
mkdir -p "$ROOTFS/usr/share/pixmaps"

# 图标版（圆角徽章 + 烛焰，用于「关于」对话框 / 应用列表）
# 浅蓝 + 白主色：白色徽章底 + 蓝色烛焰，浅色界面下不突兀
cat > "$ROOTFS/usr/share/pixmaps/trochlius-logo.svg" <<'EOF'
<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="0 0 256 256">
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#ffffff"/>
      <stop offset="0.55" stop-color="#eaf4ff"/>
      <stop offset="1" stop-color="#cfe4ff"/>
    </linearGradient>
    <linearGradient id="fl" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#9fd6ff"/>
      <stop offset="0.6" stop-color="#409eff"/>
      <stop offset="1" stop-color="#2b6fd0"/>
    </linearGradient>
  </defs>
  <rect x="12" y="12" width="232" height="232" rx="56" fill="url(#bg)"/>
  <rect x="13" y="13" width="230" height="230" rx="55" fill="none" stroke="#bcdcff" stroke-width="2"/>
  <path d="M128 54 C152 92 172 110 164 156 C158 190 128 206 128 206 C128 206 98 190 92 156 C84 110 104 92 128 54 Z" fill="url(#fl)"/>
  <path d="M128 100 C139 122 148 136 144 162 C141 182 128 192 128 192 C128 192 115 182 112 162 C108 136 117 122 128 100 Z" fill="#ffffff" opacity="0.92"/>
  <rect x="112" y="150" width="32" height="42" rx="8" fill="#123a5f"/>
  <rect x="112" y="150" width="32" height="10" rx="5" fill="#409eff"/>
</svg>
EOF
# os-release LOGO=trochlius-os 指向的文件
cp "$ROOTFS/usr/share/pixmaps/trochlius-logo.svg" "$ROOTFS/usr/share/pixmaps/trochlius-os.svg"

# 文字版（烛焰 + TrochliusOS 字标，用于 GDM 登录界面底部）
# 登录页改成浅蓝 + 白之后，字标必须用深蓝，白色字在浅底上会完全看不见
cat > "$ROOTFS/usr/share/pixmaps/trochlius-logo-text.svg" <<'EOF'
<svg xmlns="http://www.w3.org/2000/svg" width="440" height="80" viewBox="0 0 440 80">
  <defs>
    <linearGradient id="tf" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#9fd6ff"/>
      <stop offset="1" stop-color="#409eff"/>
    </linearGradient>
  </defs>
  <path d="M30 12 C42 32 52 42 48 62 C45 78 30 86 30 86 C30 86 15 78 12 62 C8 42 18 32 30 12 Z" fill="url(#tf)"/>
  <path d="M30 34 C36 46 41 54 39 66 C37 76 30 80 30 80 C30 80 23 76 21 66 C19 54 24 46 30 34 Z" fill="#ffffff" opacity="0.9"/>
  <text x="74" y="58" font-family="Noto Sans, DejaVu Sans, Helvetica, Arial, sans-serif"
        font-size="46" font-weight="700" fill="#123a5f" letter-spacing="0.5">TrochliusOS</text>
</svg>
EOF

# 覆盖 Arch 官方 logo（GDM 登录界面硬编码引用这些 pixmap），彻底换成自有品牌
if compgen -G "$ROOTFS/usr/share/pixmaps/archlinux-logo*.svg" >/dev/null; then
  for f in "$ROOTFS"/usr/share/pixmaps/archlinux-logo*.svg; do
    cp "$ROOTFS/usr/share/pixmaps/trochlius-logo-text.svg" "$f"
  done
  info "已替换 GDM 登录界面 Arch logo -> TrochliusOS 字标"
fi

# ---- GNOME 专属品牌（检测到桌面层才执行）--------------------------------------------
if [[ -x "$ROOTFS/usr/bin/gdm" ]]; then
  info "检测到 GNOME 桌面层，注入品牌化背景与主题……"

  # 生成零依赖 SVG 渐变壁纸（浅蓝渐变，右上白色光晕 + 左下蓝色柔光）
  mkdir -p "$ROOTFS/usr/share/backgrounds"
  cat > "$ROOTFS/usr/share/backgrounds/trochlius.svg" <<'EOF'
<svg xmlns="http://www.w3.org/2000/svg" width="1920" height="1080">
  <defs>
    <linearGradient id="g" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#d5e8fb"/>
      <stop offset="0.5" stop-color="#bedaf6"/>
      <stop offset="1" stop-color="#9fc3e9"/>
    </linearGradient>
    <radialGradient id="r" cx="0.82" cy="0.18" r="0.42">
      <stop offset="0" stop-color="#ffffff" stop-opacity="0.34"/>
      <stop offset="1" stop-color="#ffffff" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="b" cx="0.14" cy="0.9" r="0.5">
      <stop offset="0" stop-color="#409eff" stop-opacity="0.24"/>
      <stop offset="1" stop-color="#409eff" stop-opacity="0"/>
    </radialGradient>
  </defs>
  <rect width="1920" height="1080" fill="url(#g)"/>
  <rect width="1920" height="1080" fill="url(#r)"/>
  <rect width="1920" height="1080" fill="url(#b)"/>
</svg>
EOF

  # 全局 gsettings 默认：浅色配色 + 蓝色强调色 + Trochlius 壁纸（GDM 与用户均生效）
  # color-scheme 决定 gnome-shell 加载 gnome-shell-light.css 还是 -dark.css，
  # 因此这一项同时把顶栏 / 快捷设置 / 通知中心的配色切成浅色
  # 同时写入开箱默认应用（坞收藏夹）与窗口按钮，免去首次登录后的手工配置
  cat > "$ROOTFS/usr/share/glib-2.0/schemas/40_trochlius.gschema.override" <<'EOF'
[org.gnome.desktop.background]
picture-uri='file:///usr/share/backgrounds/trochlius.svg'
picture-uri-dark='file:///usr/share/backgrounds/trochlius.svg'
primary-color='#c8e0fa'

[org.gnome.desktop.interface]
color-scheme='prefer-light'
accent-color='blue'

# 区域格式：locale.conf 管的是 LC_MESSAGES（界面翻译），而日期/数字/货币格式
# 由 glib 的 LC_TIME/LC_NUMERIC 读取，GNOME 单独存在 system.locale 的 region 键里。
# 不写这一项时，即使界面已是中文，日历仍显示 "December"、时间仍是 12 小时制。
[org.gnome.system.locale]
region='zh_CN.UTF-8'

[org.gnome.shell]
favorite-apps=['firefox.desktop', 'org.gnome.Nautilus.desktop', 'org.gnome.Terminal.desktop', 'org.gnome.TextEditor.desktop', 'org.gnome.Calculator.desktop', 'org.gnome.Loupe.desktop', 'org.gnome.Papers.desktop', 'io.github.celluloid_player.Celluloid.desktop', 'org.gnome.SystemMonitor.desktop', 'org.gnome.Settings.desktop']

[org.gnome.desktop.wm.preferences]
button-layout='appmenu:minimize,maximize,close'

# 本镜像不装 usbguard，关闭 USB 防护插件避免登录时 "Failed to fetch USBGuard parameters" 报错
[org.gnome.desktop.privacy]
usb-protection=false
EOF

  # 重新编译 gsettings（chroot 内执行保证依赖链完整）
  arch-chroot "$ROOTFS" glib-compile-schemas /usr/share/glib-2.0/schemas \
    || die "gsettings 编译失败"

  # ---- GDM 登录页底色：把主题 CSS 里写死的深灰改成浅蓝渐变 ---------------------------
  # 机理：greeter 的背景既不是 org.gnome.desktop.background，也不是锁屏壁纸，而是
  #       gnome-shell 主题 CSS 里的 #lockDialogGroup 节点。GNOME 45 起该节点在
  #       light / dark / high-contrast 三套 CSS 里都写死为 background-color: #222226，
  #       所以只改 gsettings 的 color-scheme 只会让卡片变浅、底色仍是深灰。
  # 解法：解包 gnome-shell-theme.gresource → 把三套 CSS 的该节点换成浅蓝到白的竖向
  #       渐变（St 主题支持 background-gradient-* 属性，light.css 里本来就在用）
  #       → 用 rootfs 自带的 glib-compile-resources 按上游同样的 --compress 重新打包。
  patch_gdm_lock_background() {
    local GR="$ROOTFS/usr/share/gnome-shell/gnome-shell-theme.gresource"
    [[ -f "$GR" ]] || { warn "未找到 gnome-shell 主题包，跳过登录页底色修改"; return 0; }
    command -v gresource >/dev/null 2>&1 || {
      warn "宿主缺少 gresource 工具，跳过登录页底色修改（登录页将保持深灰）"
      return 0
    }

    local T="$ROOTFS/var/tmp/gshell-theme"
    rm -rf "$T"
    mkdir -p "$T"
    cp "$GR" "$T/.original"

    local p base
    while read -r p; do
      [[ -n "$p" ]] || continue
      base="${p#/org/gnome/shell/theme/}"
      mkdir -p "$T/$(dirname "$base")"
      gresource extract "$GR" "$p" > "$T/$base" || { warn "资源解包失败: $p"; return 1; }
    done < <(gresource list "$GR")

    local css top bottom
    for css in gnome-shell-light.css gnome-shell-dark.css gnome-shell-high-contrast.css; do
      [[ -f "$T/$css" ]] || continue
      # 浅色方案（含高对比）用浅蓝→白；深色方案仍保留深色调，避免深色桌面上
      # 突然弹出一块刺眼的白底，同时把中性灰换成品牌深蓝
      if [[ "$css" == "gnome-shell-dark.css" ]]; then
        top="#12304d"; bottom="#0a1a2b"
      else
        top="#b6d5f4"; bottom="#dcf0ff"
      fi
      # 先归一化：若本函数之前已经改过（块变成多行渐变），先还原成上游的单行形态，
      # 保证本阶段可重复执行（重跑时结果始终一致）
      sed -z -i -E \
        "s/#lockDialogGroup \{\n  background-color: #[0-9a-fA-F]{3,8};\n  background-gradient-direction: vertical;\n  background-gradient-start: #[0-9a-fA-F]{3,8};\n  background-gradient-end: #[0-9a-fA-F]{3,8}; \}/#lockDialogGroup {\n  background-color: #222226; }/g" \
        "$T/$css"
      sed -z -i -E \
        "s/#lockDialogGroup \{\n  background-color: #[0-9a-fA-F]{3,8}; \}/#lockDialogGroup {\n  background-color: ${top};\n  background-gradient-direction: vertical;\n  background-gradient-start: ${top};\n  background-gradient-end: ${bottom}; }/g" \
        "$T/$css"

      # 登录/锁屏界面在上游是按"深色登录底图"设计的：顶栏文字、用户头像、登录提示
      # 文字、锁屏时钟等全部写死为白色/近白色。本镜像把登录底图换成浅蓝渐变后这些
      # 元素几乎不可见，故浅色系变体统一改为品牌深蓝系，并把顶栏底色改成浅蓝
      # （桌面顶栏同理，避免整屏发白）。深色变体保留上游白色文字。
      sed -i '/^\/\* trochlius-greeter-contrast begin \*\//,/^\/\* trochlius-greeter-contrast end \*\//d' "$T/$css"
      if [[ "$css" != "gnome-shell-dark.css" ]]; then
        cat >> "$T/$css" <<'EOF'
/* trochlius-greeter-contrast begin */
#panel {
  background-color: #b3d1ee;
  box-shadow: inset 0 -0.5px 0 0 rgba(18, 48, 77, 0.28);
}
#overviewGroup {
  background-color: #c8e0fa;
}
#panel.login-screen .panel-button,
#panel.login-screen .panel-button.clock-display,
#panel.unlock-screen .panel-button,
#panel.unlock-screen .panel-button.clock-display {
  color: #12304d;
  text-shadow: none;
}
#panel.login-screen .panel-button:hover,
#panel.login-screen .panel-button:focus,
#panel.unlock-screen .panel-button:hover,
#panel.unlock-screen .panel-button:focus {
  box-shadow: inset 0 0 0 100px rgba(18, 48, 77, 0.1) !important;
}
#panel.login-screen .panel-button:active,
#panel.login-screen .panel-button:checked,
#panel.unlock-screen .panel-button:active,
#panel.unlock-screen .panel-button:checked {
  box-shadow: inset 0 0 0 100px rgba(18, 48, 77, 0.18) !important;
}
.login-dialog .user-widget .user-widget-label,
.unlock-dialog .user-widget .user-widget-label {
  color: #12304d;
}
.login-dialog .user-widget .user-icon,
.unlock-dialog .user-widget .user-icon {
  background-color: rgba(18, 48, 77, 0.1);
  color: #12304d;
}
.login-dialog-message,
.login-dialog-message-hint,
.login-dialog-banner-view .login-dialog-banner {
  color: #3f6f9f;
}
.login-dialog .login-dialog-prompt-entry,
.unlock-dialog .login-dialog-prompt-entry {
  background-color: rgba(255, 255, 255, 0.72);
  color: #12304d;
}
.login-dialog .login-dialog-prompt-entry:hover,
.unlock-dialog .login-dialog-prompt-entry:hover {
  background-color: rgba(255, 255, 255, 0.88);
  color: #12304d;
}
.login-dialog .login-dialog-prompt-entry:insensitive,
.unlock-dialog .login-dialog-prompt-entry:insensitive {
  background-color: rgba(255, 255, 255, 0.45);
  color: rgba(18, 48, 77, 0.5);
}
.login-dialog .login-dialog-prompt-entry StLabel.hint-text,
.unlock-dialog .login-dialog-prompt-entry StLabel.hint-text {
  color: rgba(18, 48, 77, 0.55);
}
.login-dialog-button.next-button,
.login-dialog-button.a11y-button,
.login-dialog-button.cancel-button,
.login-dialog-button.switch-user-button,
.login-dialog-button.login-dialog-auth-menu-button,
.login-dialog-button.login-dialog-session-list-button {
  color: #12304d;
  background-color: rgba(255, 255, 255, 0.62);
}
.login-dialog-button.next-button:hover,
.login-dialog-button.a11y-button:hover,
.login-dialog-button.cancel-button:hover,
.login-dialog-button.switch-user-button:hover,
.login-dialog-button.login-dialog-auth-menu-button:hover,
.login-dialog-button.login-dialog-session-list-button:hover {
  background-color: rgba(255, 255, 255, 0.8);
}
.unlock-dialog-clock {
  color: #12304d;
}
.unlock-dialog-clock .unlock-dialog-clock-hint {
  color: #3f6f9f;
}
.login-dialog .login-dialog-auth-list-title,
.unlock-dialog .login-dialog-auth-list-title {
  color: #12304d !important;
  background-color: rgba(18, 48, 77, 0.1) !important;
}
.login-dialog .login-dialog-auth-list-item {
  color: #12304d;
  background-color: rgba(255, 255, 255, 0.78);
}
.login-dialog .login-dialog-auth-list-item:hover {
  background-color: rgba(255, 255, 255, 0.92);
}
.login-dialog .login-dialog-auth-list-item:active {
  background-color: rgba(255, 255, 255, 0.6);
}
.login-dialog .login-dialog-auth-list-item:selected,
.login-dialog .login-dialog-auth-list-item:focus {
  color: #12304d;
  background-color: rgba(255, 255, 255, 0.94);
  box-shadow: inset 0 0 0 2px rgba(64, 158, 255, 0.55) !important;
}
.login-dialog .login-dialog-auth-list-item-title {
  color: #12304d;
}
.login-dialog .login-dialog-auth-list-item-subtitle {
  color: #4a6f92;
}
.login-dialog-not-listed-button {
  color: #12304d;
  background-color: rgba(255, 255, 255, 0.7);
}
.login-dialog-not-listed-button:hover {
  color: #12304d;
  background-color: rgba(255, 255, 255, 0.88);
}
.login-dialog-not-listed-button:active {
  color: #12304d;
  background-color: rgba(255, 255, 255, 0.6);
}
.login-dialog-not-listed-label {
  color: #3f6f9f;
}
.login-dialog-user-list-view .login-dialog-user-list .login-dialog-user-list-item {
  color: #12304d;
  background-color: rgba(255, 255, 255, 0.78);
}
.login-dialog-user-list-view .login-dialog-user-list .login-dialog-user-list-item:hover {
  color: #12304d;
  background-color: rgba(255, 255, 255, 0.92);
}
.login-dialog-user-list-view .login-dialog-user-list .login-dialog-user-list-item:active {
  color: #12304d;
  background-color: rgba(255, 255, 255, 0.6);
}
.login-dialog-user-list-view .login-dialog-user-list .login-dialog-user-list-item:selected,
.login-dialog-user-list-view .login-dialog-user-list .login-dialog-user-list-item:focus {
  color: #12304d;
  background-color: rgba(255, 255, 255, 0.96);
  box-shadow: inset 0 0 0 2px rgba(64, 158, 255, 0.55) !important;
}
.login-dialog-user-list-view .login-dialog-user-list .login-dialog-user-list-item:selected:hover,
.login-dialog-user-list-view .login-dialog-user-list .login-dialog-user-list-item:focus:hover {
  background-color: #ffffff;
}
.login-dialog-user-list-view .login-dialog-user-list .login-dialog-user-list-item:insensitive {
  color: rgba(18, 48, 77, 0.5);
  background-color: rgba(255, 255, 255, 0.5);
}
.login-dialog-item-icon {
  color: #12304d;
}
.unlock-dialog-notifications-container .message,
.unlock-dialog-notifications-container .unlock-dialog-notification-source,
.unlock-dialog-notifications-container .message .message-header {
  color: #12304d;
  background-color: rgba(18, 48, 77, 0.08);
}
.unlock-dialog-notification-count-text {
  color: #12304d;
  background-color: rgba(18, 48, 77, 0.12);
}
.screen-shield-background {
  background-color: #b6d5f4;
  background-gradient-direction: vertical;
  background-gradient-start: #b6d5f4;
  background-gradient-end: #dcf0ff;
}
.modal-dialog {
  background-color: #f2f9ff;
  box-shadow: inset 0 0 0 1px rgba(18, 48, 77, 0.12);
}
.modal-dialog .modal-dialog-button-box .modal-dialog-button {
  color: #12304d;
  background-color: rgba(64, 158, 255, 0.16);
}
.modal-dialog .modal-dialog-button-box .modal-dialog-button:hover {
  color: #12304d;
  background-color: rgba(64, 158, 255, 0.24);
}
.modal-dialog .modal-dialog-button-box .modal-dialog-button:active {
  color: #12304d;
  background-color: rgba(64, 158, 255, 0.3);
}
.modal-dialog .modal-dialog-button-box .modal-dialog-button:checked {
  color: #ffffff;
  background-color: #3d92f0;
}
.modal-dialog .modal-dialog-button-box .modal-dialog-button:checked:hover {
  background-color: #4f9ef4;
}
.modal-dialog .modal-dialog-button-box .modal-dialog-button:checked:active {
  background-color: #3485e2;
}
.modal-dialog .modal-dialog-button-box .modal-dialog-button:focus {
  box-shadow: inset 0 0 0 2px rgba(64, 158, 255, 0.65) !important;
}
/* trochlius-greeter-contrast end */
EOF
      fi
    done

    {
      echo '<?xml version="1.0" encoding="UTF-8"?>'
      echo '<gresources>'
      echo '  <gresource prefix="/org/gnome/shell/theme">'
      while read -r p; do
        [[ -n "$p" ]] || continue
        # 新版 glib-compile-resources 已移除 --compress 命令行开关，
        # 压缩只能写在 XML 里：上游 CSS 本就是 zlib 压缩的，保持同样处理
        echo "    <file compressed=\"true\">${p#/org/gnome/shell/theme/}</file>"
      done < <(gresource list "$GR")
      echo '  </gresource>'
      echo '</gresources>'
    } > "$T/theme.gresource.xml"

    if arch-chroot "$ROOTFS" glib-compile-resources \
         --sourcedir /var/tmp/gshell-theme \
         --target /usr/share/gnome-shell/gnome-shell-theme.gresource \
         /var/tmp/gshell-theme/theme.gresource.xml; then
      info "已改写 GDM 登录页底色为浅蓝渐变"
    else
      warn "主题包重新打包失败，回滚为原文件"
      cp "$T/.original" "$GR"
    fi
    rm -rf "$T"
  }
  patch_gdm_lock_background

  # ---- 用户级默认输入法（仅登录后的桌面会话，不污染 GDM greeter）--------------------
  # 为什么不写进全局 override：greeter 也读全局默认，会尝试拉起 libpinyin 引擎
  # （40M 词典加载，软件渲染下超过 gnome-shell 的 20s 超时，日志里会留下
  #  ibusManager setEngine 的 Gio.IOErrorEnum 堆栈）。改为只预置 trochlius 用户
  # 的 dconf 库，greeter 保持纯 US 键盘，登录后仍是「美式键盘 + 智能拼音」。
  USER_NAME="${TROCHLIUS_USERNAME:-trochlius}"
  if [[ -d "$ROOTFS/home/$USER_NAME" ]] && [[ -x "$ROOTFS/usr/bin/dconf" ]]; then
    info "预置用户输入法默认值（美式键盘 + 智能拼音）……"
    rm -rf "$ROOTFS/var/tmp/dktmp"
    mkdir -p "$ROOTFS/var/tmp/dktmp/keys"
    cat > "$ROOTFS/var/tmp/dktmp/keys/trochlius.key" <<'EOF'
[org/gnome/desktop/input-sources]
sources=[('xkb', 'us'), ('ibus', 'libpinyin')]
EOF
    # dconf compile 生成与 dconf 服务同格式的二进制库，无需 dbus 会话
    arch-chroot "$ROOTFS" dconf compile /var/tmp/dktmp/db /var/tmp/dktmp/keys \
      || die "dconf 用户默认库生成失败"
    mkdir -p "$ROOTFS/home/$USER_NAME/.config/dconf"
    cp "$ROOTFS/var/tmp/dktmp/db" "$ROOTFS/home/$USER_NAME/.config/dconf/user"
    chown -R "$(arch-chroot "$ROOTFS" id -u "$USER_NAME"):$(arch-chroot "$ROOTFS" id -g "$USER_NAME")" \
      "$ROOTFS/home/$USER_NAME/.config"
    chmod 700 "$ROOTFS/home/$USER_NAME/.config/dconf"
    rm -rf "$ROOTFS/var/tmp/dktmp"
  fi

  # X11 / XWayland 应用的输入法环境变量（Wayland 原生应用走 text-input 协议，
  # 不读这些变量；但 Firefox 走 XWayland、其他 GTK/X11 程序必须靠它们才能用拼音）
  # 不写 QT_IM_MODULE：本镜像未装 Qt 的 ibus 插件，设了反而会让 Qt 程序报插件缺失
  sed -i '/^QT_IM_MODULE=/d' "$ROOTFS/etc/environment" 2>/dev/null || true
  if ! grep -q '^GTK_IM_MODULE=ibus' "$ROOTFS/etc/environment" 2>/dev/null; then
    info "写入 ibus 输入法环境变量（/etc/environment）……"
    cat >> "$ROOTFS/etc/environment" <<'EOF'
GTK_IM_MODULE=ibus
XMODIFIERS=@im=ibus
EOF
  fi

  # ---- 消除"日志滚完 → GDM 登录界面"之间的黑屏空档 ---------------------------------
  # 机理：GDM 的 mutter 接管 DRM master 时会销毁 fbdev 并关闭 CRTC，帧缓冲控制台瞬间
  #       变黑；而 Wayland 合成器第一帧要等 gnome-shell greeter 初始化完成（软件渲染下
  #       可达 10 秒以上），这段空档就是用户看到的纯黑。
  # 解法：引入 plymouth 作为"品牌画面持有者"。它在 GDM 启动前接管 DRM 并绘制品牌，
  #       GDM 启动时调用 `plymouth quit --retain-splash`——保留最后一帧于扫描缓冲后退出，
  #       mutter 直到绘制出第一帧才换缓冲，于是品牌画面无缝过渡到登录界面，全程无黑屏。
  info "注入 plymouth 品牌过渡画面（消除登录前黑屏）……"
  PLY_THEME="$ROOTFS/usr/share/plymouth/themes/trochlius"
  mkdir -p "$PLY_THEME"

  # 品牌素材（与 GDM 登录界面同一套烛焰 + 字标视觉；浅底故字标用深蓝）
  cat > "$PLY_THEME/logo.svg" <<'EOF'
<svg xmlns="http://www.w3.org/2000/svg" width="520" height="120" viewBox="0 0 520 120">
  <defs>
    <linearGradient id="tf" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#9fd6ff"/>
      <stop offset="1" stop-color="#409eff"/>
    </linearGradient>
  </defs>
  <path d="M56 18 C76 50 92 66 86 96 C81 118 56 130 56 130 C56 130 31 118 26 96 C20 66 36 50 56 18 Z" fill="url(#tf)"/>
  <path d="M56 52 C66 72 74 84 71 102 C68 116 56 122 56 122 C56 122 44 116 41 102 C38 84 46 72 56 52 Z" fill="#ffffff" opacity="0.9"/>
  <text x="118" y="86" font-family="Noto Sans, DejaVu Sans, Helvetica, Arial, sans-serif"
        font-size="60" font-weight="700" fill="#123a5f" letter-spacing="1">TrochliusOS</text>
</svg>
EOF
  # 副标题用中文标语；字体显式指定 Noto Sans CJK SC，避免中文被渲染成方块
  cat > "$PLY_THEME/hint.svg" <<'EOF'
<svg xmlns="http://www.w3.org/2000/svg" width="520" height="48" viewBox="0 0 520 48">
  <text x="260" y="32" text-anchor="middle"
        font-family="Noto Sans CJK SC, Noto Sans, DejaVu Sans, sans-serif"
        font-size="24" font-weight="500" fill="#4a86c8" letter-spacing="4">简 约 · 快 捷 · 迅 捷</text>
</svg>
EOF

  # plymouth 背景：构建期预渲染的整屏位图，与壁纸同一套浅蓝渐变。
  # 不用 Window.SetBackgroundTopColor/BottomColor 的原因（实测本机 plymouth 26.134）：
  # 该渐变填充路径会把蓝色通道按 1 位量化，用 4×4 Bayer 图案抖成 0/255 交替，
  # 整屏看起来发黄（背景 234,245,255 被抖成 234,245,0 / 234,245,255 相间的条纹）。
  # 图片 blit 路径没有这个问题（徽标/状态文字颜色精确），所以背景走位图 + 运行时缩放。
  cat > "$PLY_THEME/background.svg" <<'EOF'
<svg xmlns="http://www.w3.org/2000/svg" width="1600" height="1000">
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#b9d8f6"/>
      <stop offset="0.55" stop-color="#cbe6fb"/>
      <stop offset="1" stop-color="#dcf0ff"/>
    </linearGradient>
    <radialGradient id="glow" cx="0.5" cy="0.42" r="0.5">
      <stop offset="0" stop-color="#ffffff" stop-opacity="0.34"/>
      <stop offset="1" stop-color="#ffffff" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="tint" cx="0.1" cy="0.95" r="0.55">
      <stop offset="0" stop-color="#409eff" stop-opacity="0.14"/>
      <stop offset="1" stop-color="#409eff" stop-opacity="0"/>
    </radialGradient>
  </defs>
  <rect width="1600" height="1000" fill="url(#bg)"/>
  <rect width="1600" height="1000" fill="url(#glow)"/>
  <rect width="1600" height="1000" fill="url(#tint)"/>
</svg>
EOF

  # plymouth 只认位图，用 rootfs 内的 librsvg 渲染（避免引入 ImageMagick 这类重依赖）
  if [[ -x "$ROOTFS/usr/bin/rsvg-convert" ]]; then
    run_chroot rsvg-convert -w 520 -h 120 /usr/share/plymouth/themes/trochlius/logo.svg \
      -o /usr/share/plymouth/themes/trochlius/logo.png
    run_chroot rsvg-convert -w 520 -h 48 /usr/share/plymouth/themes/trochlius/hint.svg \
      -o /usr/share/plymouth/themes/trochlius/hint.png
    run_chroot rsvg-convert -w 1600 -h 1000 /usr/share/plymouth/themes/trochlius/background.svg \
      -o /usr/share/plymouth/themes/trochlius/background.png
  else
    warn "rootfs 缺少 rsvg-convert，plymouth 品牌图无法渲染，将回退默认主题"
  fi

  # ---- 中文状态行：构建期预渲染成位图 -------------------------------------------------
  # 为什么不直接 Image.Text 画中文：plymouth 运行在 initramfs 里，那里只有 plymouth
  # hook 复制的一份 Plymouth.ttf（Noto Sans），没有任何 CJK 字体，画中文只会得到方块；
  # 而把 NotoSansCJK-Regular.ttc（19M）塞进 initramfs 会把镜像撑大约 10M（压缩后），
  # 直接抵消本项目的开机/内存优化目标。
  # 状态文案集合是固定的 34 条，构建期用 rsvg-convert 渲染成位图（合计约 200K），
  # 运行时只做「中文文案 → 文件名」映射，零字体依赖、零运行时开销。
  # 注意：这里的文案必须与下方主题脚本 friendly_status() 的返回值逐字一致，
  # 不一致只会退化成默认文案（不会报错，但该阶段文案不精确）。
  STATUS_MESSAGES=(
    '正在启动 TrochliusOS'
    '正在加载内核模块'
    '正在检测硬件'
    '正在启动系统日志'
    '正在更新系统文档'
    '正在设置控制台'
    '正在重挂根文件系统'
    '正在应用内核参数'
    '正在初始化随机数'
    '正在准备系统文件'
    '正在创建系统用户'
    '正在生成网络配置'
    '正在启动 DNS 解析'
    '正在同步系统时钟'
    '正在配置网络'
    '正在启动会话管理'
    '正在加载用户数据库'
    '正在启用用户会话'
    '正在记录启动信息'
    '正在完成系统初始化'
    '正在配置压缩交换空间'
    '正在启动消息总线'
    '正在更新库缓存'
    '正在启动权限服务'
    '正在启动账户服务'
    '正在启动远程访问'
    '正在启动登录界面'
    '正在准备启动画面'
    '正在启动串口控制台'
    '正在挂载虚拟文件系统'
    '正在挂载内核文件系统'
    '正在挂载临时存储'
    '正在启用压缩交换空间'
    '正在挂载根文件系统'
  )

  declare -A STATUS_PNG
  st_i=1
  for st_msg in "${STATUS_MESSAGES[@]}"; do
    STATUS_PNG["$st_msg"]=$(printf 'st_%02d.png' "$st_i")
    st_i=$((st_i + 1))
  done
  STATUS_DEFAULT="${STATUS_PNG[${STATUS_MESSAGES[0]}]}"

  if [[ -x "$ROOTFS/usr/bin/rsvg-convert" ]]; then
    # 统一 640×44 画布、文字居中：所有状态图同宽，脚本里直接以屏幕中线对齐
    for st_msg in "${STATUS_MESSAGES[@]}"; do
      cat > "$ROOTFS/var/tmp/ply-status.svg" <<SVG
<svg xmlns="http://www.w3.org/2000/svg" width="640" height="44" viewBox="0 0 640 44">
  <text x="320" y="33" text-anchor="middle"
        font-family="Noto Sans CJK SC, Noto Sans, sans-serif"
        font-size="24" font-weight="500" fill="#1f4a75">${st_msg}</text>
</svg>
SVG
      run_chroot rsvg-convert -w 640 -h 44 /var/tmp/ply-status.svg \
        -o "/usr/share/plymouth/themes/trochlius/${STATUS_PNG[$st_msg]}" \
        || warn "状态文案渲染失败: $st_msg"
    done
    rm -f "$ROOTFS/var/tmp/ply-status.svg"
  fi

  # 生成「中文文案 → PNG 文件名」的 plymouth script 分支代码
  STATUS_IFS=""
  for st_msg in "${STATUS_MESSAGES[@]}"; do
    printf -v st_line '  if (zh == "%s")\n    { return "%s"; }\n' \
      "$st_msg" "${STATUS_PNG[$st_msg]}"
    STATUS_IFS+="$st_line"
  done

  cat > "$PLY_THEME/trochlius.plymouth" <<'EOF'
[Plymouth Theme]
Name=TrochliusOS
Description=TrochliusOS brand splash (simple / fast / swift)
ModuleName=script

[script]
ImageDir=/usr/share/plymouth/themes/trochlius
ScriptFile=/usr/share/plymouth/themes/trochlius/trochlius.script
EOF

  # 脚本主题：浅蓝到白的竖向渐变背景 + 略虚化的烛焰字标 + 图标下方一行实时状态文字。
  #   - logo / hint 固定透明度 0.7：script 插件没有模糊滤镜，用「低透明度 + 浅色背景」
  #     呈现「略微虚化」的观感，让注意力落到下方那行实时状态
  #   - 状态行由 Plymouth.SetUpdateStatusFunction 驱动，文字来自 `plymouth update --status`
  #   - GDM 调用 `plymouth quit --retain-splash` 时触发 SetQuitFunction：把 logo/hint
  #     透明度恢复为 1、隐藏状态行，保证保留下来的最后一帧与登录界面无缝衔接
  # plymouth script 语法要点（实测本机 plymouth 26.134 的 script 插件）：
  #   1) 函数参数必须用「逗号」分隔、以「)」结尾：SetBackgroundTopColor (0.918, 0.957, 1.0)
  #      官方示例里的空格分隔写法在本版本会直接报
  #      "Function parameters should be separated with a ','"，整个主题解析失败→纯黑屏。
  #   2) Sprite() 必须传一个 image 参数（Sprite(Image("x.png"))），不能空参调用。
  #   3) 函数体必须用花括号 {} 包裹，不支持 `end` 关键字。
  #   4) 参数个数可少于函数签名（如 Image.Text 只给 text/r/g/b 也能跑）。
  #   5) 不要用 SetBackgroundTopColor/BottomColor 做渐变：本版本会把蓝通道按 1 位
  #      量化抖动，整屏发黄；窗口底色只保留纯白（255 抖动后仍是 255），渐变交给
  #      background.png 位图 sprite。
  # 任何一处写错，整个主题都会解析失败，plymouth 只能输出纯黑——这正是此前
  # 「滚完自检日志到 GDM 之间那段黑屏」的真正根因。
  cat > "$PLY_THEME/trochlius.script" <<EOF
Window.SetBackgroundTopColor (1.000, 1.000, 1.000);
Window.SetBackgroundBottomColor (1.000, 1.000, 1.000);

screen.x = Window.GetX ();
screen.y = Window.GetY ();
screen.w = Window.GetWidth ();
screen.h = Window.GetHeight ();
screen.cx = screen.x + screen.w / 2;
screen.cy = screen.y + screen.h / 2;

# 整屏浅蓝→白渐变背景：构建期渲染好的位图，按当前分辨率缩放后贴在 z=0
background.image = Image ("background.png");
background.sprite = Sprite (background.image.Scale (screen.w, screen.h));
background.sprite.SetX (screen.x);
background.sprite.SetY (screen.y);
background.sprite.SetZ (0);

logo.image = Image ("logo.png");
logo.sprite = Sprite (logo.image);
logo.top = screen.cy - logo.image.GetHeight () / 2 - 40;
logo.sprite.SetX (screen.cx - logo.image.GetWidth () / 2);
logo.sprite.SetY (logo.top);
logo.sprite.SetZ (10);
logo.sprite.SetOpacity (0.7);

hint.image = Image ("hint.png");
hint.sprite = Sprite (hint.image);
hint.top = logo.top + logo.image.GetHeight () + 6;
hint.sprite.SetX (screen.cx - hint.image.GetWidth () / 2);
hint.sprite.SetY (hint.top);
hint.sprite.SetZ (10);
hint.sprite.SetOpacity (0.7);

statusline.top = hint.top + hint.image.GetHeight () + 28;
statusline.sprite = Sprite (logo.image);
statusline.sprite.SetX (screen.cx - logo.image.GetWidth () / 2);
statusline.sprite.SetY (statusline.top);
statusline.sprite.SetZ (11);

# systemd 在进入 systemd 阶段后才会开始推状态，先放一句默认文案，避免图标下方空着
# 文案是构建期预渲染的位图：initramfs 内没有 CJK 字体，Image.Text 画中文只会得到方块
statusline.image = Image ("${STATUS_DEFAULT}");
statusline.sprite.SetImage (statusline.image);
statusline.sprite.SetX (screen.cx - statusline.image.GetWidth () / 2);
statusline.sprite.SetOpacity (1);

# systemd 推过来的状态是原始 unit 名（如 systemd-journald.service），这里翻成一句人话；
# 未收录的 unit 原样显示，保证任何阶段都有内容可看。
fun friendly_status (text)
{
  if (text == "kmod-static-nodes.service")
    { return "正在加载内核模块"; }
  if (text == "systemd-modules-load.service")
    { return "正在加载内核模块"; }
  if (text == "systemd-udevd.service")
    { return "正在检测硬件"; }
  if (text == "systemd-udev-trigger.service")
    { return "正在检测硬件"; }
  if (text == "systemd-udev-load-credentials.service")
    { return "正在检测硬件"; }
  if (text == "systemd-journald.service")
    { return "正在启动系统日志"; }
  if (text == "systemd-journal-flush.service")
    { return "正在启动系统日志"; }
  if (text == "systemd-journal-catalog-update.service")
    { return "正在更新系统文档"; }
  if (text == "systemd-vconsole-setup.service")
    { return "正在设置控制台"; }
  if (text == "systemd-remount-fs.service")
    { return "正在重挂根文件系统"; }
  if (text == "systemd-sysctl.service")
    { return "正在应用内核参数"; }
  if (text == "systemd-random-seed.service")
    { return "正在初始化随机数"; }
  if (text == "systemd-tmpfiles-setup-dev-early.service")
    { return "正在准备系统文件"; }
  if (text == "systemd-tmpfiles-setup-dev.service")
    { return "正在准备系统文件"; }
  if (text == "systemd-tmpfiles-setup.service")
    { return "正在准备系统文件"; }
  if (text == "systemd-sysusers.service")
    { return "正在创建系统用户"; }
  if (text == "systemd-network-generator.service")
    { return "正在生成网络配置"; }
  if (text == "systemd-resolved.service")
    { return "正在启动 DNS 解析"; }
  if (text == "systemd-timesyncd.service")
    { return "正在同步系统时钟"; }
  if (text == "systemd-networkd.service")
    { return "正在配置网络"; }
  if (text == "systemd-networkd-persistent-storage.service")
    { return "正在配置网络"; }
  if (text == "systemd-logind.service")
    { return "正在启动会话管理"; }
  if (text == "systemd-userdbd.service")
    { return "正在加载用户数据库"; }
  if (text == "systemd-userdb-load-credentials.service")
    { return "正在加载用户数据库"; }
  if (text == "systemd-user-sessions.service")
    { return "正在启用用户会话"; }
  if (text == "systemd-update-utmp.service")
    { return "正在记录启动信息"; }
  if (text == "systemd-update-done.service")
    { return "正在完成系统初始化"; }
  if (text == "systemd-zram-setup@zram0.service")
    { return "正在配置压缩交换空间"; }
  if (text == "dbus-broker.service")
    { return "正在启动消息总线"; }
  if (text == "ldconfig.service")
    { return "正在更新库缓存"; }
  if (text == "polkit.service")
    { return "正在启动权限服务"; }
  if (text == "accounts-daemon.service")
    { return "正在启动账户服务"; }
  if (text == "sshd.service")
    { return "正在启动远程访问"; }
  if (text == "gdm.service")
    { return "正在启动登录界面"; }
  if (text == "plymouth-start.service")
    { return "正在准备启动画面"; }
  if (text == "plymouth-read-write.service")
    { return "正在准备启动画面"; }
  if (text == "serial-getty@ttyS0.service")
    { return "正在启动串口控制台"; }
  if (text == "dev-hugepages.mount")
    { return "正在挂载虚拟文件系统"; }
  if (text == "dev-mqueue.mount")
    { return "正在挂载虚拟文件系统"; }
  if (text == "sys-fs-fuse-connections.mount")
    { return "正在挂载虚拟文件系统"; }
  if (text == "sys-kernel-debug.mount")
    { return "正在挂载内核文件系统"; }
  if (text == "sys-kernel-tracing.mount")
    { return "正在挂载内核文件系统"; }
  if (text == "sys-kernel-config.mount")
    { return "正在挂载内核文件系统"; }
  if (text == "tmp.mount")
    { return "正在挂载临时存储"; }
  if (text == "dev-zram0.swap")
    { return "正在启用压缩交换空间"; }
  if (text == "-.mount")
    { return "正在挂载根文件系统"; }
  return text;
}

# 中文文案 → 构建期预渲染位图。未收录的 unit（friendly_status 原样返回的字符串）
# 走默认分支，屏幕始终有内容，不会因为缺图而留白
fun status_image_for (zh)
{
${STATUS_IFS}  return "${STATUS_DEFAULT}";
}

fun update_status_callback (text)
{
  statusline.image = Image (status_image_for (friendly_status (text)));
  statusline.sprite.SetImage (statusline.image);
  statusline.sprite.SetX (screen.cx - statusline.image.GetWidth () / 2);
  statusline.sprite.SetOpacity (1);
}

fun quit_callback ()
{
  logo.sprite.SetOpacity (1);
  hint.sprite.SetOpacity (1);
  statusline.sprite.SetOpacity (0);
}

Plymouth.SetUpdateStatusFunction (update_status_callback);
Plymouth.SetQuitFunction (quit_callback);
EOF

  # ---- 状态行数据源：systemd 原生支持 ------------------------------------------------
  # 实测本机 systemd 262 编译了 plymouth 支持：每个 unit 开始启动时会把原始 unit 名
  # 直接推给 plymouthd（日志里可见 `updating status to 'systemd-journald.service'`），
  # 因此不再需要额外的上报器；状态翻译已在主题脚本的 friendly_status() 里完成。
  # 上一版遗留的上报器文件与单元一并清理，避免两套机制互相覆盖。
  # 注意：单元文件被删除后，残留的 *.wants 符号链接会让 systemd 每次开机报
  # "Failed to load ... No such file"，因此两个 target 下的链接都要清掉。
  rm -f "$ROOTFS/usr/local/bin/trochlius-splash-status"
  rm -f "$ROOTFS/usr/lib/systemd/system/trochlius-splash-status.service"
  rm -f "$ROOTFS/etc/systemd/system/trochlius-splash-status.service"
  rm -f "$ROOTFS/etc/systemd/system/sysinit.target.wants/trochlius-splash-status.service"
  rm -f "$ROOTFS/etc/systemd/system/multi-user.target.wants/trochlius-splash-status.service"

  mkdir -p "$ROOTFS/etc/plymouth"
  cat > "$ROOTFS/etc/plymouth/plymouthd.conf" <<'EOF'
[Daemon]
Theme=trochlius
ShowDelay=2
DeviceTimeout=3
EOF

  # 采用 plymouth 原生早期启动机制（plymouth-start.service，在 sysinit 阶段拉起）。
  # 关键：它必须在内核 cmdline 带 `splash` 时才真正接管 DRM/framebuffer——因为只有
  # 在启动最早期，fbcon 尚未独占显示，plymouthd 才抢得到 KMS master 并绘制品牌画面。
  # 若等到 multi-user 之后（fbcon 已占用显示）再手动拉起 plymouthd，则渲染不出任何
  # 东西，屏幕上只剩一片黑（这正是上一版黑屏的根因）。
  # ShowDelay=2：实测 plymouthd 启动到 GDM 接管 DRM 之间只有约 5 秒窗口，
  # 若延迟设成 15 秒，splash 永远等不到绘制时机，屏幕会冻结在最后一屏内核日志上
  # （这正是「滚完自检日志到 GDM 之间那段空档」的第二个成因）。
  # 取 2 秒既留出极短日志窗口，又保证 splash 一定能在 GDM 之前接管显示。
  #
  # 仍必须屏蔽两个会出问题的官方单元：
  #   1) multi-user.target.wants/plymouth-quit-wait.service —— ExecStart 是
  #      `plymouth --wait` 且 TimeoutSec=0，只要 plymouthd 存活就无限阻塞，
  #      造成 "A start job is running for Hold until boot process finishes up" 死锁。
  #   2) multi-user.target.wants/plymouth-quit.service —— GDM 会 Conflicts 它并
  #      自行 `plymouth quit --retain-splash`（保留最后一帧），交给 GDM 处理即可。
  ln -sf /dev/null "$ROOTFS/etc/systemd/system/plymouth-quit.service"
  ln -sf /dev/null "$ROOTFS/etc/systemd/system/plymouth-quit-wait.service"

  # 旧的 tty1 预写方案已被 plymouth 接力取代，清掉以免两套机制打架
  rm -f "$ROOTFS/etc/systemd/system/gdm.service.d/10-trochlius-prelude.conf"
  rmdir "$ROOTFS/etc/systemd/system/gdm.service.d" 2>/dev/null || true
  rm -f "$ROOTFS/usr/local/bin/trochlius-gdm-prelude"

  info "已配置 plymouth 早期 splash（ShowDelay=2，品牌画面无缝接续到 GDM）"
fi

ok "阶段 50 品牌包装完成"
echo "  身份    : TrochliusOS $VERSION_ID (简 · 捷 · 迅)"
echo "  os-release : $(head -1 "$ROOTFS/etc/os-release")"
if [[ -x "$ROOTFS/usr/bin/gdm" ]]; then
  echo "  壁纸    : /usr/share/backgrounds/trochlius.svg (SVG 渐变)"
fi