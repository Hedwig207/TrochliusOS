<#
.TrochliusOS 构建托盘脚本（Windows 侧）
将仓库同步进 WSL 本地文件系统后在内部构建，避免跨盘 flaky 访问。

用法:
  .\build.ps1            # 跑完整流水线（默认 desktop 桌面 profile）
  .\build.ps1 10         # 只跑阶段 10
  .\build.ps1 00 --rebuild
  .\build.ps1 40 -Profile minimal   # 纯命令行 profile 的阶段 40
#>
param(
  [string]$stage = "all",
  [switch]$rebuild,
  [switch]$detach,
  [ValidateSet("desktop","minimal")]
  [string]$Profile = "desktop"
)

$distro = "Ubuntu"
$localSrc = Get-Location
$savedCwd = $localSrc.Path

# WSL 无法翻译 F:\ 这类盘符路径，调用 wsl.exe 前把 cwd 切到一个可翻译目录，结束后还原
function Invoke-Wsl([string]$bashCode, [switch]$asRoot) {
  Set-Location "$env:SystemRoot"
  try {
    if ($asRoot) {
      & wsl -u root -e bash -c $bashCode
    } else {
      & wsl -e bash -c $bashCode
    }
  } finally {
    Set-Location $savedCwd
  }
}

# 动态探测 WSL 默认用户的 HOME（普通用户的家目录才能通过 \\wsl$ UNC 写入）
$userHome = @(Invoke-Wsl 'getent passwd $(id -un) | cut -d: -f6') |
  Where-Object { $_ } | Select-Object -Last 1
$userHome = $userHome.Trim()
$wslRoot = "\\wsl.localhost\$distro$userHome\trochlius-os"

# 确保镜像目录存在（默认用户身份创建）
Invoke-Wsl "mkdir -p `"$userHome/trochlius-os`"" | Out-Null

Write-Host "[build] 同步仓库 -> WSL ($userHome/trochlius-os)" -ForegroundColor Cyan
robocopy $localSrc.Path $wslRoot /MIR /XD .git out trochlius-work /XF *.iso *.tar.zst *.img /NFL /NDL /NJH | Out-Null
if ($LASTEXITCODE -gt 7) {
  Write-Host "[build] 同步失败 (robocopy exit=$LASTEXITCODE)" -ForegroundColor Red
  exit $LASTEXITCODE
}

$extra = " $stage"
if ($rebuild) { $extra = " $stage --rebuild" }

Write-Host "[build] >> build.sh$extra (profile=$Profile)" -ForegroundColor Cyan
if ($detach) {
  # 方案：Start-Process 拉一个隐藏的独立 wsl.exe 长驻 VM（客户端存活 = VM 不回收）。
  #       PS5.1 的 Start-Process 不会给数组参数补引号，必须把 -c 整串预拼成带引号的一条。
  #       构建脚本 run-background.sh 自行把输出写入 WSL 内 log.txt。
  $rebuildFlag = ''
  if ($rebuild) { $rebuildFlag = ' --rebuild' }
  $inner = "TROCHLIUS_WORK_ROOT=$userHome/trochlius-work TROCHLIUS_PROFILE=$Profile bash $userHome/trochlius-os/build/scripts/run-background.sh $stage$rebuildFlag"
  $argline = "-u root -e bash `"$inner`""
  $p = Start-Process wsl.exe -WorkingDirectory "$env:SystemRoot" -ArgumentList $argline -WindowStyle Hidden -PassThru
  "$($p.Id) $userHome/trochlius-work/log.txt" | Out-File (Join-Path $localSrc.Path "out\trochlius-build.pid") -Encoding ascii
  Write-Host "[build] 后台构建已启动 (wsl pid=$($p.Id))" -ForegroundColor Magenta
  Write-Host "[build] 日志: $userHome/trochlius-work/log.txt" -ForegroundColor Magenta
  Write-Host "[build] 跟踪: wsl -e tail -n 20 $userHome/trochlius-work/log.txt" -ForegroundColor Magenta
} else {
  Invoke-Wsl -asRoot "TROCHLIUS_WORK_ROOT=$userHome/trochlius-work TROCHLIUS_PROFILE=$Profile bash $userHome/trochlius-os/build/scripts/build.sh$extra"
  if ($LASTEXITCODE -ne 0) {
    Write-Host "[build] FAILED (exit=$LASTEXITCODE)" -ForegroundColor Red
    exit $LASTEXITCODE
  }
  Write-Host "[build] DONE" -ForegroundColor Green
}