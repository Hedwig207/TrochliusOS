<#
.TrochliusOS 推送脚本（Windows 侧）
把当前工作区提交并推送到 GitHub 远端仓库。

用法:
  .\push.ps1                           # 提交全部改动并推送
  .\push.ps1 -Message "精简字体"        # 指定提交信息
  .\push.ps1 -DryRun                   # 只列出将要提交的文件，不提交不推送

首次运行会自动完成三件事：
  1. git init（默认分支 main）
  2. 配置 origin 指向 GitHub 仓库
  3. 接上远端已有的提交历史（远端 LICENSE 保留，不会被删除）
#>
param(
  [string]$Message,
  [string]$Url = 'https://github.com/Hedwig207/TrochliusOS.git',
  [string]$Remote = 'origin',
  [string]$Branch = 'main',
  [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $MyInvocation.MyCommand.Definition)

function Say-Step([string]$t) { Write-Host "`n==> $t" -ForegroundColor Cyan }
function Say-Ok([string]$t)   { Write-Host "  [ok] $t" -ForegroundColor Green }
function Say-Warn([string]$t) { Write-Host "  [!]  $t" -ForegroundColor Yellow }

# git 失败时 PowerShell 不会抛异常，只靠 $LASTEXITCODE 才能判断，
# 不检查就会把「推送失败」当成成功静默放过。
# 反过来，$ErrorActionPreference='Stop' 会把 git 写到 stderr 的普通信息
# （如 "fatal: not a git repository"、push 进度条）当成终止性错误，
# 所以调用期间临时降级为 Continue，退出码由本函数自己判断。
function Invoke-Git {
  param([Parameter(ValueFromRemainingArguments = $true)][string[]]$GitArgs)
  $prev = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $out = & git @GitArgs 2>&1
    $code = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $prev
  }
  if ($code -ne 0) {
    throw ("git " + ($GitArgs -join ' ') + " 失败：`n" + (($out | Out-String).Trim()))
  }
  return @($out | ForEach-Object { [string]$_ })
}

function Try-Git {
  param([Parameter(ValueFromRemainingArguments = $true)][string[]]$GitArgs)
  $prev = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $out = & git @GitArgs 2>&1
    $code = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $prev
  }
  return [pscustomobject]@{
    Ok  = ($code -eq 0)
    Out = @($out | ForEach-Object { [string]$_ })
  }
}

Say-Step '检查 git'
$v = Try-Git --version
if (-not $v.Ok) {
  Write-Host '  [x] 未找到 git，请先安装 Git for Windows' -ForegroundColor Red
  exit 1
}
Say-Ok $v.Out[0]

Say-Step '准备仓库'
$repo = Try-Git rev-parse --is-inside-work-tree
if (-not $repo.Ok) {
  Invoke-Git init -q -b $Branch | Out-Null
  Say-Ok "已初始化本地仓库（默认分支 $Branch）"
} else {
  Say-Ok '本地仓库已存在'
}

# unborn 状态下 branch --show-current 仍能取到 HEAD 指向的分支名
$cur = (Try-Git branch --show-current).Out -join ''
if ($cur -and $cur -ne $Branch) {
  Say-Warn "当前分支是 $cur，将推送到该分支（忽略 -Branch $Branch）"
  $Branch = $cur
}

Say-Step "配置远端 $Remote"
$getUrl = Try-Git remote get-url $Remote
if (-not $getUrl.Ok) {
  Invoke-Git remote add $Remote $Url | Out-Null
  Say-Ok "已添加 $Remote -> $Url"
} else {
  $now = $getUrl.Out -join ''
  if ($now -ne $Url) {
    Invoke-Git remote set-url $Remote $Url | Out-Null
    Say-Warn "$Remote 原地址 $now 已改为 $Url"
  } else {
    Say-Ok "$Remote -> $Url"
  }
}

Say-Step '检查提交身份'
$n = (Try-Git config --get user.name).Out -join ''
if (-not $n) {
  Invoke-Git config --local user.name 'Hedwig207' | Out-Null
  Say-Warn '未配置 user.name，已设为 Hedwig207（仅本仓库）'
} else {
  Say-Ok "user.name = $n"
}
$e = (Try-Git config --get user.email).Out -join ''
if (-not $e) {
  Invoke-Git config --local user.email 'Hedwig207@users.noreply.github.com' | Out-Null
  Say-Warn '未配置 user.email，已设为 GitHub noreply 地址（仅本仓库）'
} else {
  Say-Ok "user.email = $e"
}

Say-Step '拉取远端状态'
$hasRemoteBranch = $false
$f = Try-Git fetch --prune $Remote $Branch
if ($f.Ok) {
  $hasRemoteBranch = (Try-Git rev-parse --verify --quiet "refs/remotes/$Remote/$Branch").Ok
  Say-Ok ("远端分支 $Remote/$Branch " + $(if ($hasRemoteBranch) { '存在' } else { '尚不存在' }))
} else {
  Say-Warn '拉取远端失败（网络或凭据问题），跳过历史合并，直接尝试推送'
}

# 本地还没有任何提交、而远端已有提交时，直接把分支指针指到远端提交再 reset --hard：
# 这样远端文件（LICENSE）会落到工作区并被保留，本地未跟踪文件不受影响。
# 若改用 reset --soft，索引为空会导致提交把 LICENSE 记成「已删除」。
$hasLocal = (Try-Git rev-parse --verify --quiet HEAD).Ok
if (-not $hasLocal -and $hasRemoteBranch) {
  $sha = (Invoke-Git rev-parse "refs/remotes/$Remote/$Branch") -join ''
  Invoke-Git update-ref "refs/heads/$Branch" $sha | Out-Null
  Invoke-Git reset --hard | Out-Null
  Say-Ok ("已接上远端历史 " + $sha.Substring(0, 7) + "，远端已有文件保留")
  $hasLocal = $true
}

Say-Step '收集改动'
Invoke-Git add -A | Out-Null
$lines = @((Try-Git diff --cached --name-status).Out | Where-Object { $_ -match '^[A-Z]' })
$added = @($lines | Where-Object { $_ -match '^A' }).Count
$mod   = @($lines | Where-Object { $_ -match '^M' }).Count
$del   = @($lines | Where-Object { $_ -match '^D' }).Count
if ($lines.Count -gt 0) {
  $lines | Select-Object -First 20 | ForEach-Object { Write-Host ('    ' + ($_ -replace "`t", '  ')) }
  if ($lines.Count -gt 20) { Write-Host ('    ... 另有 ' + ($lines.Count - 20) + ' 个文件') }
  Say-Ok ("共 " + $lines.Count + " 个文件：新增 " + $added + " / 修改 " + $mod + " / 删除 " + $del)
} else {
  Say-Ok '工作区没有新改动'
}

if ($DryRun) {
  Say-Step 'DryRun：撤销暂存，不提交也不推送'
  Invoke-Git reset -q | Out-Null
  Write-Host ("`n  远端地址: " + $Url)
  exit 0
}

if ($lines.Count -gt 0) {
  if (-not $Message) { $Message = '同步工作区 ' + (Get-Date -Format 'yyyy-MM-dd HH:mm') }
  Say-Step "提交：$Message"
  Invoke-Git commit -q -m $Message | Out-Null
  Say-Ok ('已提交 ' + ((Invoke-Git rev-parse --short HEAD) -join ''))
} elseif (-not $hasLocal) {
  Say-Warn '没有可提交的内容，且仓库尚无任何提交，无法推送'
  exit 1
}

if ($hasRemoteBranch) {
  $behindText = (Try-Git rev-list --count "HEAD..refs/remotes/$Remote/$Branch").Out -join ''
  if ($behindText -match '^\d+$' -and [int]$behindText -gt 0) {
    Say-Step "远端领先 $behindText 个提交，先变基"
    Invoke-Git rebase "refs/remotes/$Remote/$Branch" | Out-Null
    Say-Ok '变基完成'
  }
}

Say-Step "推送到 $Remote/$Branch"
$prev = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
  & git push -u $Remote $Branch
  $pushCode = $LASTEXITCODE
} finally {
  $ErrorActionPreference = $prev
}
if ($pushCode -ne 0) {
  Write-Host "`n  [x] 推送失败" -ForegroundColor Red
  Write-Host @'
  常见原因与处理：
    1) 缺少访问凭据：GitHub 已不支持账号密码登录，需用 Personal Access Token
       - 生成地址: https://github.com/settings/tokens  勾选 repo 权限
       - 提示输入时：用户名填 GitHub 用户名，密码填该 Token
    2) 凭据已过期：清理后重试
       cmdkey /list | findstr github
    3) 网络不可达：确认能打开 https://github.com
'@ -ForegroundColor Yellow
  exit 1
}

$sha = (Invoke-Git rev-parse --short HEAD) -join ''
$web = $Url -replace '\.git$', ''
Say-Step '完成'
Write-Host ('  提交 : ' + $sha)
Write-Host ('  分支 : ' + $Branch)
Write-Host ('  仓库 : ' + $web) -ForegroundColor Cyan