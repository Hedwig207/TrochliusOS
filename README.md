# TrochliusOS — 简 · 捷 · 迅

> 开机快 · 操作简 · 体积轻
> 一个从零构建的 Linux 发行版，基于 Arch 二进制包底座 + 定制内核

## 三字真言

| 字 | 含义 | 落地手段 |
|---|---|---|
| **简** | 只装必要之物，界面克制，操作直接 | 精简包列单、GNOME 无冗余应用、一个命令完成安装 |
| **捷** | 轻量内核，去冗余服务，指令干脆 | 定制内核、剪裁 systemd 服务、pacman 并行下载 |
| **迅** | 开机快、响应快、安装快 | systemd 并行启动、zram、noatime、数秒进桌面 |

## 特性

- 🖥️ **GNOME 桌面**（默认），图形会话 / 纯命令行双模式可选
- ⚡ 定制登录启动优化：剪裁服务、zram 内存压缩、noatime 挂载
- 📦 继承 pacman 生态，快速、简洁、滚动更新的软件仓库
- 🏷️ 完整发行版品牌：os-release、motd、壁纸、fastfetch 等
- 🛠️ 全流程自动化构建（WSL2 / 任意 Linux 均可）

## 技术底座

- **包管理**：pacman（Arch 二进制仓库）
- **内核**：后续阶段替换为定制 `linux-trochlius`（快速启动配置、去 initramfs 提速）
- **启动**：systemd 调优 + systemd-boot / GRUB
- **会话**：GNOME（desktop profile）/ 纯 CLI（minimal profile）

## 项目结构

```
TrochliusOS/
├── README.md
├── build/
│   ├── scripts/            # 构建流水线（阶段 00 ~ 99）
│   │   ├── build.sh        # 总入口：build.sh [阶段号|all]
│   │   └── lib/common.sh   # 共享函数库
│   ├── config/             # 构建配置
│   │   ├── pacman.conf.in  # pacman 配置模板
│   │   └── packages.*.x86_64  # 各 profile 包列单
│   └── overlay/            # 覆盖进 rootfs 的自定义文件
└── out/                    # 产物（rootfs、ISO）
```

## 构建流程

| 阶段 | 脚本 | 内容 |
|---|---|---|
| 00 | prepare | 在宿主 WSL 安装构建工具链 |
| 10 | rootfs | pacstrap 生成基础 rootfs |
| 20 | configure | locale、主机名、用户等基础配置 |
| 30 | tune | 启动优化（服务剪裁、zram、noatime） |
| 40 | desktop | GNOME 桌面层 + 双模式会话 |
| 50 | branding | 发行版品牌、壁纸、LOGO |
| 60 | install | 生成可引导镜像 / ISO |
| 99 | verify | 启动校验 |

## 构建命令（Windows + WSL2）

```powershell
# 方式一：PowerShell 一键执行
.\build.ps1                    # 完整流水线（自动同步仓库进 WSL）
.\build.ps1 10                 # 只跑阶段 10
.\build.ps1 00 --rebuild       # 强制重跑

# 方式二：直接在 WSL 里执行（root）
wsl -u root -e bash -c "bash /root/trochlius-os/build/scripts/build.sh 00"
```

> `build.ps1` 会将仓库同步到 WSL 内部文件系统（`/root/trochlius-os`）再构建，
> 构建产物存放在 `~/trochlius-work`，源码/配置在 win 侧仓库保持版本管理。

## 推送到 GitHub

```powershell
.\push.ps1                          # 提交全部改动并推送
.\push.ps1 -Message "精简字体"       # 指定提交信息
.\push.ps1 -DryRun                  # 只列出将要提交的文件，不提交不推送
```

> 首次运行会自动 `git init`、配置 `origin`，并把远端已有的提交历史接上
> （远端 `LICENSE` 保留，不会被覆盖或记成删除）。
> 构建产物与调试残留（`out/`、`tmp/`、`build/tmp-*`、`*.log`、`*.ppm`、`*.fd`）
> 由 `.gitignore` 排除，不会进仓库。

## 阶段目标（Roadmap）

- [x] 阶段 00：宿主机工具链就绪
- [ ] 阶段 10：基础 rootfs（pacstrap）
- [ ] 阶段 20：基础系统配置
- [ ] 阶段 30：启动性能调优
- [ ] 阶段 40：GNOME 桌面层
- [ ] 阶段 50：品牌包装
- [ ] 阶段 60：可引导镜像 / ISO
- [ ] 阶段 99：开机自测

## 许可

GNU General Public License v3.0（GPL-3.0），全文见 [LICENSE](LICENSE)。