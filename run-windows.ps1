# TrochliusOS - Windows one-click QEMU runner (WHPX accelerated, GTK window)
# Usage:  double-click run-windows.cmd   (or)   powershell -ExecutionPolicy Bypass -File run-windows.ps1
param(
    [string]$Iso,
    [int]$Mem = 1024,
    [int]$Cpus = 1,
    [ValidateSet('whpx', 'tcg')][string]$Accel = 'whpx',
    [ValidateSet('uefi', 'bios')][string]$Firmware = 'uefi',
    [switch]$NoStage
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition

# out\ 里会同时存在历史版本（trochliusos-1.0 / -26.01 ...）与测试产物。写死文件名
# 会导致启动到旧镜像，所以默认取最近构建的那一个，测试产物除外。
if (-not $Iso) {
    $outDir = Join-Path $scriptDir 'out'
    $candidates = Get-ChildItem -Path $outDir -Filter 'trochliusos-*.iso' -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notlike 'trochliusos-qemu-test*' } |
        Sort-Object LastWriteTime -Descending
    if ($candidates) {
        $Iso = $candidates[0].FullName
    } else {
        $Iso = Join-Path $outDir 'trochliusos-26.01-x86_64.iso'
    }
    Write-Host ("  ISO: {0}" -f (Split-Path -Leaf $Iso)) -ForegroundColor Cyan
}
if (-not (Test-Path $Iso)) {
    Write-Host "[!] ISO not found: $Iso" -ForegroundColor Red
    exit 1
}

# The ISO is read end-to-end by the guest. On a USB stick (~15 MB/s) that alone
# costs ~90 s and the boot looks frozen. Stage a copy on the fastest local disk:
# the first run pays a one-off copy, every later boot is SSD-fast.
if (-not $NoStage) {
    try {
        $isoItem = Get-Item $Iso
        $isoLetter = (Split-Path -Qualifier $Iso).TrimEnd(':')
        $isoVol = Get-Volume -DriveLetter $isoLetter -ErrorAction SilentlyContinue
        if ($isoVol -and $isoVol.DriveType -ne 'Fixed') {
            $need = $isoItem.Length * 2
            $fastVol = Get-Volume |
                Where-Object { $_.DriveType -eq 'Fixed' -and $_.SizeRemaining -gt $need } |
                Sort-Object SizeRemaining -Descending |
                Select-Object -First 1
            if ($fastVol) {
                $cacheDir = Join-Path ($fastVol.DriveLetter + ':\') 'TrochliusOS-cache'
                $cacheIso = Join-Path $cacheDir $isoItem.Name
                $stale = $true
                if (Test-Path $cacheIso) {
                    $c = Get-Item $cacheIso
                    $stale = ($c.Length -ne $isoItem.Length) -or ($c.LastWriteTimeUtc -lt $isoItem.LastWriteTimeUtc)
                }
                if ($stale) {
                    if (-not (Test-Path $cacheDir)) { New-Item -ItemType Directory -Path $cacheDir | Out-Null }
                    Write-Host ''
                    Write-Host ("  Caching ISO to {0} (one time, ~1-2 min)..." -f $cacheDir) -ForegroundColor Yellow
                    Copy-Item $Iso $cacheIso -Force
                    Write-Host '  ISO cached.' -ForegroundColor Green
                }
                $Iso = $cacheIso
            }
        }
    } catch {
        Write-Host ("[!] ISO staging skipped: {0}" -f $_.Exception.Message) -ForegroundColor DarkYellow
    }
}

$qemu = (Get-Command qemu-system-x86_64 -ErrorAction SilentlyContinue).Source
if (-not $qemu) {
    foreach ($p in @(
        'C:\Program Files\qemu\qemu-system-x86_64.exe',
        'C:\Program Files (x86)\qemu\qemu-system-x86_64.exe',
        'C:\qemu\qemu-system-x86_64.exe'
    )) {
        if (Test-Path $p) { $qemu = $p; break }
    }
}
if (-not $qemu) {
    Write-Host '[!] qemu-system-x86_64 not found. Please install QEMU (https://www.qemu.org/download/#windows).' -ForegroundColor Red
    exit 1
}

# UEFI firmware: QEMU ships EDK2 as a split pflash pair (code + vars template).
$qemuShare = Join-Path (Split-Path -Parent $qemu) 'share'
$codeFd    = Join-Path $qemuShare 'edk2-x86_64-code.fd'
$varsTpl   = Join-Path $qemuShare 'edk2-i386-vars.fd'

$useUefi = $Firmware -eq 'uefi'
if ($useUefi -and ((-not (Test-Path $codeFd)) -or (-not (Test-Path $varsTpl)))) {
    Write-Host '[!] EDK2 UEFI firmware not found in QEMU share dir, falling back to BIOS.' -ForegroundColor Yellow
    $useUefi = $false
}

# NVRAM must be writable. We overwrite a fresh copy from the template on every
# run on purpose: a leftover NVRAM from a failed/aborted boot can hold a stale
# boot order or a shell entry, which makes every later launch fail again.
# A fixed path is safe because the single-instance guard below forbids overlap.
$varsCopy = $null
if ($useUefi) {
    $varsCopy = Join-Path $env:TEMP 'trochliusos-uefi-vars.fd'
    Copy-Item $varsTpl $varsCopy -Force
}

Write-Host '====================================================' -ForegroundColor Cyan
Write-Host '            TrochliusOS  -  QEMU Launcher'           -ForegroundColor Cyan
Write-Host '====================================================' -ForegroundColor Cyan
Write-Host ("  QEMU   : {0}" -f $qemu)
Write-Host ("  ISO    : {0}" -f $Iso)
Write-Host ("  Accel  : {0}   Mem: {1} MB   CPUs: {2}" -f $Accel, $Mem, $Cpus)
Write-Host ("  Firmware: {0}" -f $(if ($useUefi) { 'UEFI (EDK2)' } else { 'BIOS (SeaBIOS)' }))
Write-Host ''
Write-Host '  Tip: to exit the VM, close the QEMU window or press Ctrl+Alt+G then Ctrl+C.' -ForegroundColor DarkGray
Write-Host '  Tip: 1 vCPU is deliberate -- WHPX deadlocks multi-core guests. -Cpus 2 may hang.' -ForegroundColor DarkGray
Write-Host '  Tip: if WHPX fails on your PC, run with  -Accel tcg' -ForegroundColor DarkGray
Write-Host '  Tip: UEFI boots ~30s faster than BIOS; use  -Firmware bios  to switch back.' -ForegroundColor DarkGray
Write-Host ''

# Build ONE pre-quoted command line string.
# PowerShell's array ArgumentList (and the & call operator) mangles values that
# contain spaces or commas, which silently breaks -drive / -device specs.
# Passing a single string keeps every token exactly as written.
function Get-ArgLine {
    param([string]$AccelMode)

    # -smp 1 by default. This is the fix for the failure that looks like a dead
    # window: with 2+ vCPUs under WHPX, QEMU drops the guest's interrupt-vector-0
    # APIC IPIs ("warning: Ignoring request for interrupt vector 0") and the
    # guest SMP deadlocks early in boot -- the GTK window shows uninitialised
    # video garbage and goes "not responding". One vCPU never sends those IPIs,
    # so the boot is deterministic (verified to the GDM login screen).
    # The guest is small enough that 1 vCPU is not a bottleneck.
    # -cpu qemu64 likewise: WHPX runs on the host CPU anyway, so QEMU only
    # warns "host doesn't support requested feature" and still boots. Passing
    # -cpu host makes it worse (the guest then uses XSAVES/AVX-512 state WHPX
    # mishandles and spins forever with the display never initialised).
    $cpuModel = 'qemu64'

    $parts = @(
        '-machine q35',
        "-accel $AccelMode",
        "-cpu $cpuModel",
        "-smp $Cpus",
        "-m $Mem"
    )

    if ($useUefi) {
        $parts += @(
            "-drive `"if=pflash,format=raw,readonly=on,file=$codeFd`"",
            "-drive `"if=pflash,format=raw,file=$varsCopy`"",
            '-device virtio-scsi-pci,id=scsi0',
            "-drive `"if=none,id=cd0,media=cdrom,file=$Iso`"",
            '-device scsi-cd,drive=cd0,bus=scsi0.0'
        )
    } else {
        $parts += @("-cdrom `"$Iso`"", '-boot d')
    }

    $parts += @(
        '-vga std',
        '-device qemu-xhci',
        '-device usb-tablet',
        '-netdev user,id=net0',
        '-device virtio-net-pci,netdev=net0',
        '-display gtk',
        '-name TrochliusOS'
    )

    return ($parts -join ' ')
}

# Refuse to start a second VM: two instances fight over the same ISO/disk
# handles and the second one boots into the UEFI shell instead of the OS.
$running = @(Get-Process qemu-system-x86_64 -ErrorAction SilentlyContinue)
if ($running.Count -gt 0) {
    Write-Host '[!] A QEMU window is already open. Close it, then run this again.' -ForegroundColor Yellow
    exit 1
}

# QEMU reserves the whole guest RAM up front, so it must fit in COMMIT memory
# (RAM + page-file head-room), not just free RAM. When commit is exhausted
# (e.g. a large editor with many windows eats it) QEMU still starts, but its
# vCPUs never run: the GTK window shows "not responding" and the guest stalls
# near 450 MB. Warn with the real numbers so the cause is obvious.
$osInfo       = Get-CimInstance Win32_OperatingSystem
$freeCommitMB = [int]($osInfo.FreeVirtualMemory / 1024)
$freePhysMB   = [int]($osInfo.FreePhysicalMemory / 1024)
if ($freeCommitMB -lt ($Mem + 256)) {
    Write-Host ("[!] Only {0} MB commit memory free, the VM needs {1} MB (free RAM {2} MB)." -f $freeCommitMB, $Mem, $freePhysMB) -ForegroundColor Yellow
    Write-Host '    Free commit = RAM + page file. Close apps / extra editor windows,' -ForegroundColor DarkGray
    Write-Host '    restart the editor, or enlarge the page file.  Lower the VM:  -Mem 1024' -ForegroundColor DarkGray
    Write-Host ''
}

# Watches the freshly started QEMU and decides whether its vCPUs are really
# executing. The failure mode this catches is a dead WHPX partition: QEMU runs,
# draws its window, but the guest never advances and CPU time stops climbing.
function Test-VcpuRunning {
    param($Proc)

    Start-Sleep -Seconds 7
    if ($Proc.HasExited) { return $false }

    $Proc.Refresh()
    $cpuBefore = $Proc.TotalProcessorTime.TotalSeconds

    Start-Sleep -Seconds 12
    if ($Proc.HasExited) { return $false }

    $Proc.Refresh()
    $cpuAfter = $Proc.TotalProcessorTime.TotalSeconds

    # CPU time is the only reliable signal: a healthy guest burns about one
    # CPU-second per wall-second, and even its slow phases (UEFI, reading the
    # ISO, decompressing the kernel) keep that going. Guest memory is NOT a
    # signal: it plateaus near 460 MB for a while during those phases, and
    # treating that plateau as a stall killed perfectly healthy boots.
    return (($cpuAfter - $cpuBefore) -ge 2.0)
}

# QEMU's GTK window is created behind the window that is active at launch and
# Windows may not raise it on its own, so it looks like nothing happened. This
# helper finds the window and brings it up, and is also used by the launch loop
# as the signal that QEMU got far enough to create its display.
if (-not ('QemuWindow' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public class QemuWindow
{
    private delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] private static extern int GetClassName(IntPtr hWnd, StringBuilder sb, int max);
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hWnd, int cmd);
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hWnd);

    public static int ShowGuestWindows(uint pid)
    {
        int shown = 0;
        EnumWindows(delegate(IntPtr hWnd, IntPtr lParam)
        {
            uint wpid;
            GetWindowThreadProcessId(hWnd, out wpid);
            if (wpid != pid) return true;

            var sb = new StringBuilder(256);
            GetClassName(hWnd, sb, 256);
            string cls = sb.ToString();

            if (cls == "ConsoleWindowClass" || cls == "CASCADIA_HOSTING_WINDOW_CLASS")
                return true;

            ShowWindow(hWnd, 9); // SW_RESTORE: show it and un-minimise it
            SetForegroundWindow(hWnd);
            shown++;
            return true;
        }, IntPtr.Zero);
        return shown;
    }
}
'@
}

# Retry ladder, because the stall above is intermittent and the fix is simply
# a clean restart:
#   1. whpx, as asked for.
#   2. whpx again, after letting the previous WHPX partition drain (force-killing
#      QEMU leaves it busy for a moment, and a new partition created too early
#      is one reason the vCPUs stay dead).
#   3. tcg, which never touches WHPX and therefore always boots (slower).
$accelMode = $Accel
$code      = 1
for ($attempt = 1; $attempt -le 3; $attempt++) {

    if ($attempt -eq 3 -and $accelMode -eq 'whpx') {
        $accelMode = 'tcg'
        Write-Host ''
        Write-Host '[!] WHPX would not start the guest twice; switching to TCG (software CPU).' -ForegroundColor Yellow
        Write-Host '    It boots fine but is slower. Restarting Windows usually clears WHPX.' -ForegroundColor DarkGray
    }

    Write-Host ("  Starting QEMU (attempt {0}, accel {1})..." -f $attempt, $accelMode) -ForegroundColor DarkGray

    # Launch QEMU through a tiny .cmd wrapper that redirects its stdout/stderr
    # to log files, and start that wrapper through the shell.
    #
    # Why not launch QEMU directly? Two hard-won constraints on this host:
    #
    #  1. It must NOT be a child process of PowerShell. With ProcessStartInfo +
    #     UseShellExecute=$false (which redirection and -NoNewWindow force),
    #     the guest reproducibly freezes at ~456 MB with CPU time stuck at
    #     9-10 s and the window reporting Responding=False. Shell launches of
    #     the same command boot to the login screen.
    #
    #  2. Its console must never be written to. QEMU is a console program and
    #     prints "warning: Ignoring request for interrupt vector 0" for every
    #     spurious APIC interrupt while booting. Consoles default to QuickEdit,
    #     so clicking inside one enters text-selection mode and blocks every
    #     console write -- and QEMU writes while holding the BQL, which freezes
    #     the whole VM. A conhost that cannot keep up with the flood stalls the
    #     guest at the same ~456 MB point.
    #
    # The wrapper satisfies both: the shell starts it, and QEMU's output goes
    # to files instead of a console, so no console write can ever block.
    $logOut = Join-Path $env:TEMP 'trochliusos-qemu-out.log'
    $logErr = Join-Path $env:TEMP 'trochliusos-qemu-err.log'
    $wrapper = Join-Path $env:TEMP 'trochliusos-qemu.cmd'
    $wrapperText = @(
        '@echo off'
        ('"' + $qemu + '" ' + (Get-ArgLine $accelMode) + ' >"' + $logOut + '" 2>"' + $logErr + '"')
    ) -join "`r`n"
    Set-Content -Path $wrapper -Value $wrapperText -Encoding ASCII

    try {
        # Minimised so the wrapper's own console does not clutter the desktop for
        # the whole life of the VM (closing that console would kill QEMU). The
        # GTK window is restored explicitly by QemuWindow::ShowGuestWindows.
        $wrapperProc = Start-Process -FilePath $wrapper -WindowStyle Minimized -PassThru
    } catch {
        Write-Host ("[!] Could not start QEMU: {0}" -f $_.Exception.Message) -ForegroundColor Red
        $code = 1
        break
    }

    # The wrapper spawns QEMU a moment later; pick up that process to watch it.
    $proc = $null
    for ($i = 0; $i -lt 40; $i++) {
        $proc = Get-Process qemu-system-x86_64 -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($proc) { break }
        if ($wrapperProc.HasExited) { break }
        Start-Sleep -Milliseconds 250
    }
    if (-not $proc) {
        Write-Host '  QEMU did not start.' -ForegroundColor DarkYellow
        Write-Host ("  Its output was logged to {0}" -f $logErr) -ForegroundColor DarkGray
        $code = 1
        Start-Sleep -Seconds 4
        continue
    }

    # Bring the GTK window to the foreground. It is created behind whatever
    # window was active, and QEMU's vCPUs run in user-mode WHPX: a window that
    # Windows treats as background can be deprioritised, which starves the
    # guest (it stops advancing near 456 MB while the window stops repainting).
    for ($i = 0; $i -lt 40; $i++) {
        if ($proc.HasExited) { break }
        if ([QemuWindow]::ShowGuestWindows([uint32]$proc.Id) -gt 0) { break }
        Start-Sleep -Milliseconds 250
    }

    if (Test-VcpuRunning $proc) {
        $code = 0
        break
    }

    # Either QEMU died on its own, or it is alive with dead vCPUs.
    $code = 1
    if (-not $proc.HasExited) {
        Write-Host '  The guest did not start; restarting QEMU...' -ForegroundColor DarkYellow
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
    } else {
        Write-Host ("  QEMU exited early (code {0})." -f $proc.ExitCode) -ForegroundColor DarkYellow
    }
    # Give WHPX time to release the partition before the next attempt.
    Start-Sleep -Seconds 6
}

if ($code -eq 0) {
    Write-Host ''
    Write-Host '  VM is running in its own window. Close the QEMU window to shut it down.' -ForegroundColor Green
} else {
    Write-Host ''
    Write-Host '[!] The VM could not be started.' -ForegroundColor Red
    Write-Host '    Close other virtualisation apps (VMware, VirtualBox, WSL, Docker),' -ForegroundColor DarkGray
    Write-Host '    then run again. A reboot also resets the WHPX partition state.' -ForegroundColor DarkGray
    Read-Host 'Press Enter to close'
}

exit $code