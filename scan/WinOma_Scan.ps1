<#
.SYNOPSIS
    WinOma Scan - read-only PC health and latency audit.
.DESCRIPTION
    Measures power, gaming, background load and hardware settings and gives two
    0-100 scores: PC HEALTH (real problems) and TUNING (Windows defaults that a
    tune-up can improve). It never changes the system and sends nothing anywhere.
    The only thing it writes is the scan code to the clipboard, and it says so
    before it does.

    Customer mode (default): a score per area, health and tuning scores, the
    estimated scores after a tune-up and a scan code. The scan code carries the
    full result, so a technician can read it with -Decode without connecting to the PC.

    Technician mode (-Technician): every check, its value and its fix.
.PARAMETER Technician
    Show every check, its value and the recommended fixes.
.PARAMETER Decode
    Read a customer's scan code (for example WS-ABCD-EFGH-JKMN-P) and show the full result.
.PARAMETER Json
    Save a JSON report to C:\ProgramData\WinOma\Logs (technician mode only).
.PARAMETER NoPause
    Exit without waiting for a key press.
.NOTES
    WinOma Optimization Service - https://winoma.app
    This file is plain ASCII, so it works however it is saved.
    For the copy you give to customers, set $AllowTechnician to $false.
#>
[CmdletBinding()]
param(
    [switch]$Technician,
    [string]$Decode = '',
    [switch]$Json,
    [switch]$NoPause
)

$ErrorActionPreference = 'SilentlyContinue'
$Version         = '1.3.3-beta'
$AllowTechnician = $false
# Scan code format. 1 = weighted sum mod 32 check (v1.2.x, still decoded),
# 2 = Damm check over GF(32) (v1.3.0, Processes = process count, still decoded),
# 3 = Damm check, Processes = measured background CPU load (v1.3.1+).
# New checks are only appended at the end of the catalog. Padding bits are '1',
# so a check added later reads as N/A (11) in older codes, never as OK (00).
$CodeFormat      = 3
$Contact         = 't.me/omarizzww'
$Website         = 'winoma.app'
$B32             = '0123456789ABCDEFGHJKMNPQRSTVWXYZ'
$Full            = [string][char]0x2588
$Empty           = [string][char]0x2591
$CpuSlices       = 4       # 4 x 2.5 s = 10 s, the median is used
$CpuSliceMs      = 2500
$BootGraceMin    = 10      # CPU / DPC are not judged in the first minutes after boot
$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
try { $Host.UI.RawUI.WindowTitle = "WinOma Scan $Version" } catch { Write-Verbose 'Could not set the window title.' }
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { Write-Verbose 'Could not switch the console to UTF-8.' }

if (-not $AllowTechnician) { $Technician = $false; $Decode = ''; $Json = $false }

$Areas = [ordered]@{
    Power      = 'Power and boot'
    Gaming     = 'Gaming and display'
    Background = 'Background load'
    Hardware   = 'Hardware and drivers'
}

# ================= Check catalog =================
# The order of this list is part of the scan code. Never reorder or remove
# entries; only add new ones at the end. Raise $CodeFormat if the meaning of
# an existing entry changes. Fixable = can be solved in a remote tune-up.
# UserFix = the customer can solve it without hardware changes.
# Kind: Health = a real problem on this PC; Tuning = a Windows default a tune-up can improve.
# Some checks become Health when they FAIL (see Get-Kind).
$Catalog = @(
    @{ Id = 'PowerPlan';      Area = 'Power';      Kind = 'Tuning'; Name = 'Power plan';            Weight = 10; Evidence = 'proven';      Fixable = $true;  Fix = 'Switch to a tuned power plan.' }
    @{ Id = 'PowerThrottle';  Area = 'Power';      Kind = 'Tuning'; Name = 'Power Throttling';      Weight = 4;  Evidence = 'situational'; Fixable = $true;  Fix = 'Turn off Power Throttling (Safe Performance Tweaks).' }
    @{ Id = 'UsbSuspend';     Area = 'Power';      Kind = 'Tuning'; Name = 'USB selective suspend'; Weight = 3;  Evidence = 'situational'; Fixable = $true;  Fix = 'Disable USB selective suspend on AC (USB Power Tweak).' }
    @{ Id = 'FastStartup';    Area = 'Power';      Kind = 'Tuning'; Name = 'Fast Startup';          Weight = 3;  Evidence = 'situational'; Fixable = $true;  Fix = 'Disable Fast Startup so every boot starts clean.' }
    @{ Id = 'GameMode';       Area = 'Gaming';     Kind = 'Tuning'; Name = 'Game Mode';             Weight = 6;  Evidence = 'situational'; Fixable = $true;  Fix = 'Turn Game Mode on.' }
    @{ Id = 'GameDvr';        Area = 'Gaming';     Kind = 'Tuning'; Name = 'Background recording';  Weight = 10; Evidence = 'proven';      Fixable = $true;  Fix = 'Turn off Game Bar background recording and captures.' }
    @{ Id = 'Hags';           Area = 'Gaming';     Kind = 'Tuning'; Name = 'GPU scheduling (HAGS)'; Weight = 4;  Evidence = 'situational'; Fixable = $true;  Fix = 'Test HAGS on and keep it if frametimes improve.' }
    @{ Id = 'RefreshRate';    Area = 'Gaming';     Kind = 'Health'; Name = 'Refresh rate';          Weight = 8;  Evidence = 'proven';      Fixable = $true;  Fix = 'Set the monitor to its highest refresh rate.' }
    @{ Id = 'MouseAccel';     Area = 'Gaming';     Kind = 'Tuning'; Name = 'Mouse acceleration';    Weight = 4;  Evidence = 'situational'; Fixable = $true;  Fix = 'Turn off Enhance pointer precision.' }
    @{ Id = 'VisualFx';       Area = 'Gaming';     Kind = 'Tuning'; Name = 'Visual effects';        Weight = 3;  Evidence = 'situational'; Fixable = $true;  Fix = 'Trim animations and transparency (System Tweaker).' }
    @{ Id = 'Processes';      Area = 'Background'; Kind = 'Health'; Name = 'Background CPU load';   Weight = 8;  Evidence = 'proven';      Fixable = $true;  Fix = 'Find what keeps the CPU busy in the background and remove or schedule it.' }
    @{ Id = 'Startup';        Area = 'Background'; Kind = 'Health'; Name = 'Startup apps';          Weight = 8;  Evidence = 'situational'; Fixable = $true;  Fix = 'Disable unneeded startup apps.' }
    @{ Id = 'RamUse';         Area = 'Background'; Kind = 'Health'; Name = 'RAM in use';            Weight = 8;  Evidence = 'proven';      Fixable = $false; UserFix = $true; Fix = 'Close or remove memory-heavy background apps.' }
    @{ Id = 'Bloat';          Area = 'Background'; Kind = 'Tuning'; Name = 'Preinstalled apps';     Weight = 6;  Evidence = 'situational'; Fixable = $true;  Fix = 'Remove unused preinstalled apps (Bloatware Remover).' }
    @{ Id = 'BgApps';         Area = 'Background'; Kind = 'Tuning'; Name = 'Background apps';       Weight = 3;  Evidence = 'situational'; Fixable = $true;  Fix = 'Stop Store apps from running in the background.' }
    @{ Id = 'Telemetry';      Area = 'Background'; Kind = 'Tuning'; Name = 'Telemetry service';     Weight = 3;  Evidence = 'situational'; Fixable = $true;  Fix = 'Disable telemetry services (Services pack).' }
    @{ Id = 'Disk';           Area = 'Background'; Kind = 'Health'; Name = 'System drive space';    Weight = 6;  Evidence = 'proven';      Fixable = $false; UserFix = $true; Fix = 'Free space on the system drive (aim for 20%+).' }
    @{ Id = 'RamChannels';    Area = 'Hardware';   Kind = 'Health'; Name = 'Memory channels';       Weight = 6;  Evidence = 'proven';      Fixable = $false; Fix = 'Use two matched modules in different channels (dual-channel).' }
    @{ Id = 'RamSpeed';       Area = 'Hardware';   Kind = 'Health'; Name = 'Memory speed';          Weight = 6;  Evidence = 'situational'; Fixable = $false; Fix = 'Enable XMP/EXPO in BIOS if the kit supports it.' }
    @{ Id = 'GpuDriver';      Area = 'Hardware';   Kind = 'Health'; Name = 'GPU driver age';        Weight = 8;  Evidence = 'proven';      Fixable = $true;  Fix = 'Clean-install the latest GPU driver.' }
    @{ Id = 'GpuMsi';         Area = 'Hardware';   Kind = 'Tuning'; Name = 'GPU MSI mode';          Weight = 3;  Evidence = 'situational'; Fixable = $true;  Fix = 'Enable MSI mode for the GPU (Hardware pack).' }
    @{ Id = 'Uptime';         Area = 'Hardware';   Kind = 'Health'; Name = 'Uptime';                Weight = 4;  Evidence = 'situational'; Fixable = $true;  Fix = 'Restart regularly (Restart, not Shut down).' }
    @{ Id = 'PendingRestart'; Area = 'Hardware';   Kind = 'Health'; Name = 'Pending restart';       Weight = 3;  Evidence = 'proven';      Fixable = $true;  Fix = 'Restart to finish pending Windows updates.' }
    @{ Id = 'Timer';          Area = 'Hardware';   Kind = 'Health'; Name = 'Timer (HPET)';          Weight = 6;  Evidence = 'situational'; Fixable = $true;  Fix = 'Remove forced HPET unless benchmarks prove it helps.' }
    @{ Id = 'Dpc';            Area = 'Hardware';   Kind = 'Health'; Name = 'DPC time (drivers)';    Weight = 4;  Evidence = 'situational'; Fixable = $true;  Fix = 'Find the driver behind high DPC time (LatencyMon) and update or replace it.' }
)

$State = @{}
$Info  = New-Object System.Collections.Generic.List[object]
$TopCpu = @()

# ================= Banner (stored as Base64 so the file stays ASCII) =================
$BannerB64 = @'
4paI4paI4pWXICAgIOKWiOKWiOKVl+KWiOKWiOKVl+KWiOKWiOKWiOKVlyAgIOKWiOKWiOKVlyDi
lojilojilojilojilojilojilZcg4paI4paI4paI4pWXICAg4paI4paI4paI4pWXIOKWiOKWiOKW
iOKWiOKWiOKVlwrilojilojilZEgICAg4paI4paI4pWR4paI4paI4pWR4paI4paI4paI4paI4pWX
ICDilojilojilZHilojilojilZTilZDilZDilZDilojilojilZfilojilojilojilojilZcg4paI
4paI4paI4paI4pWR4paI4paI4pWU4pWQ4pWQ4paI4paI4pWXCuKWiOKWiOKVkSDilojilZcg4paI
4paI4pWR4paI4paI4pWR4paI4paI4pWU4paI4paI4pWXIOKWiOKWiOKVkeKWiOKWiOKVkSAgIOKW
iOKWiOKVkeKWiOKWiOKVlOKWiOKWiOKWiOKWiOKVlOKWiOKWiOKVkeKWiOKWiOKWiOKWiOKWiOKW
iOKWiOKVkQrilojilojilZHilojilojilojilZfilojilojilZHilojilojilZHilojilojilZHi
lZrilojilojilZfilojilojilZHilojilojilZEgICDilojilojilZHilojilojilZHilZriloji
lojilZTilZ3ilojilojilZHilojilojilZTilZDilZDilojilojilZEK4pWa4paI4paI4paI4pWU
4paI4paI4paI4pWU4pWd4paI4paI4pWR4paI4paI4pWRIOKVmuKWiOKWiOKWiOKWiOKVkeKVmuKW
iOKWiOKWiOKWiOKWiOKWiOKVlOKVneKWiOKWiOKVkSDilZrilZDilZ0g4paI4paI4pWR4paI4paI
4pWRICDilojilojilZEKIOKVmuKVkOKVkOKVneKVmuKVkOKVkOKVnSDilZrilZDilZ3ilZrilZDi
lZ0gIOKVmuKVkOKVkOKVkOKVnSDilZrilZDilZDilZDilZDilZDilZ0g4pWa4pWQ4pWdICAgICDi
lZrilZDilZ3ilZrilZDilZ0gIOKVmuKVkOKVnQogICAgICAgICAg4paI4paI4paI4paI4paI4paI
4paI4pWXIOKWiOKWiOKWiOKWiOKWiOKWiOKVlyDilojilojilojilojilojilZcg4paI4paI4paI
4pWXICAg4paI4paI4pWXCiAgICAgICAgICDilojilojilZTilZDilZDilZDilZDilZ3ilojiloji
lZTilZDilZDilZDilZDilZ3ilojilojilZTilZDilZDilojilojilZfilojilojilojilojilZcg
IOKWiOKWiOKVkQogICAgICAgICAg4paI4paI4paI4paI4paI4paI4paI4pWX4paI4paI4pWRICAg
ICDilojilojilojilojilojilojilojilZHilojilojilZTilojilojilZcg4paI4paI4pWRCiAg
ICAgICAgICDilZrilZDilZDilZDilZDilojilojilZHilojilojilZEgICAgIOKWiOKWiOKVlOKV
kOKVkOKWiOKWiOKVkeKWiOKWiOKVkeKVmuKWiOKWiOKVl+KWiOKWiOKVkQogICAgICAgICAg4paI
4paI4paI4paI4paI4paI4paI4pWR4pWa4paI4paI4paI4paI4paI4paI4pWX4paI4paI4pWRICDi
lojilojilZHilojilojilZEg4pWa4paI4paI4paI4paI4pWRCiAgICAgICAgICDilZrilZDilZDi
lZDilZDilZDilZDilZ0g4pWa4pWQ4pWQ4pWQ4pWQ4pWQ4pWd4pWa4pWQ4pWdICDilZrilZDilZ3i
lZrilZDilZ0gIOKVmuKVkOKVkOKVkOKVnQ==
'@

# ================= Helpers =================
function Get-ConsoleWidth {
    $w = 0
    try { $w = $Host.UI.RawUI.WindowSize.Width } catch { Write-Verbose 'Console width unknown, using 100.' }
    if (-not $w -or $w -lt 20) { $w = 100 }
    return $w
}

function Write-Prompt {
    param([string]$Text, [ConsoleColor]$Color = 'Gray')
    Write-Host '  winoma >> ' -ForegroundColor Magenta -NoNewline
    Write-Host $Text -ForegroundColor $Color
}

function Write-Section {
    param([string]$Title)
    Write-Host ''
    Write-Host ('  ' + $Title.ToUpper()) -ForegroundColor Magenta
    Write-Host ('  ' + ('-' * 66)) -ForegroundColor DarkMagenta
}

function Write-Bar {
    param([int]$Percent, [int]$Width, [ConsoleColor]$Color)
    $filled = [int][math]::Round($Percent / 100 * $Width)
    Write-Host ($Full * $filled) -ForegroundColor $Color -NoNewline
    Write-Host ($Empty * ($Width - $filled)) -ForegroundColor DarkGray -NoNewline
}

function Get-ScoreColor {
    param([int]$Percent)
    if ($Percent -ge 75) { 'Green' } elseif ($Percent -ge 50) { 'Yellow' } else { 'Red' }
}

function Get-Grade {
    param([int]$Score)
    if ($Score -ge 90) { 'Excellent' } elseif ($Score -ge 75) { 'Good' } elseif ($Score -ge 50) { 'Needs attention' } else { 'Critical' }
}

function Write-CheckLine {
    param([string]$Status, [string]$Name, [string]$Detail)
    $color = switch ($Status) { 'OK' {'Green'} 'WARN' {'Yellow'} 'FAIL' {'Red'} 'INFO' {'Cyan'} default {'DarkGray'} }
    $label = if ($Status -eq 'SKIP') { '[N/A]' } else { '[' + $Status + ']' }
    $room  = (Get-ConsoleWidth) - 40
    if ($room -gt 10 -and $Detail.Length -gt $room) { $Detail = $Detail.Substring(0, $room - 3) + '...' }
    Write-Host '  ' -NoNewline
    Write-Host ($label.PadRight(8)) -ForegroundColor $color -NoNewline
    Write-Host ($Name.PadRight(26)) -ForegroundColor White -NoNewline
    Write-Host $Detail -ForegroundColor DarkGray
}

function Show-Banner {
    param([string]$Subtitle)
    Clear-Host
    $width = Get-ConsoleWidth
    $text  = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(($BannerB64 -replace '\s', '')))
    $lines = $text -split "`n"
    $maxLen = ($lines | Measure-Object -Property Length -Maximum).Maximum
    Write-Host ''
    if ($width -ge $maxLen + 4) {
        foreach ($l in $lines) { Write-Host ('  ' + $l) -ForegroundColor Magenta }
    } else {
        Write-Host '  W I N O M A   S C A N' -ForegroundColor Magenta
    }
    Write-Host ''
    Write-Host ("  v$Version  -  $Subtitle") -ForegroundColor DarkMagenta
    Write-Host ''
}

function Get-Reg {
    param([string]$Path, [string]$Name)
    try { (Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop).$Name } catch { $null }
}

function Set-Result {
    param([string]$Id, [ValidateSet('OK','WARN','FAIL','SKIP')][string]$Status, [string]$Detail = '')
    $script:State[$Id] = [pscustomobject]@{ Status = $Status; Detail = $Detail }
}

function Add-Info {
    param([string]$Name, [string]$Detail)
    $script:Info.Add([pscustomobject]@{ Name = $Name; Detail = $Detail })
}

function Start-Area {
    param([string]$Label)
    if (-not $Technician) { Write-Prompt ('Analyzing ' + $Label.ToLower() + '...') 'DarkGray' }
}

function Get-Median {
    param([double[]]$Values)
    $s = @($Values | Sort-Object)
    $n = $s.Count
    if ($n -eq 0) { return 0 }
    if ($n % 2) { return $s[[int][math]::Floor($n / 2)] }
    return ($s[$n / 2 - 1] + $s[$n / 2]) / 2
}

# Kind can depend on the result: an always-on recording or Power Saver on a desktop is a real problem.
function Get-Kind {
    param($Check, [string]$Status)
    if ($Status -eq 'FAIL' -and ($Check.Id -eq 'GameDvr' -or $Check.Id -eq 'PowerPlan')) { return 'Health' }
    return $Check.Kind
}

# 3 = discrete NVIDIA, 2 = discrete AMD / Intel Arc (desktop and mobile), 1 = integrated or unknown
function Get-GpuRank {
    param([string]$Name)
    if ($Name -match 'NVIDIA') { return 3 }
    if ($Name -match 'Radeon.*\bRX\b' -or $Name -match 'Arc.*\b[AB]\d{3}M?\b') { return 2 }
    if ($Name -match '\d{3}M\b|Radeon(\(TM\))?\s+Graphics|Vega') { return 1 }
    if ($Name -match 'Radeon(\(TM\))?\s*(PRO|R9|R7|VII|\d{4})') { return 2 }
    return 1
}

# Memory channel from DeviceLocator / BankLabel; $null when the board does not report it.
function Get-ChannelKey {
    param($Dimm)
    $loc  = "$($Dimm.DeviceLocator) $($Dimm.BankLabel)"
    $ctrl = ''
    if ($loc -match 'Controller\s*(\d+)') { $ctrl = $Matches[1] }
    if ($loc -match 'Channel\s*([A-H])(?![A-Z])') { return "$ctrl$($Matches[1].ToUpper())" }
    if ($loc -match 'DIMM[_\s-]?([A-H])\d') { return $Matches[1].ToUpper() }
    return $null
}

# ---------- CPU, DPC and per-process CPU from raw counters (any Windows language, no admin needed) ----------
function Get-CpuRaw {
    $h = @{}
    foreach ($p in @(Get-CimInstance Win32_PerfRawData_PerfOS_Processor -ErrorAction Stop)) {
        if ($p.Name -eq '_Total') { continue }
        $h[$p.Name] = [pscustomobject]@{
            Idle = [double]$p.PercentProcessorTime
            Dpc  = [double]$p.PercentDPCTime
            Ts   = [double]$p.Timestamp_Sys100NS
        }
    }
    return $h
}

function Get-ProcRaw {
    $h = @{}
    try {
        foreach ($p in @(Get-CimInstance Win32_PerfRawData_PerfProc_Process -ErrorAction Stop)) {
            if ($p.Name -eq '_Total' -or $p.Name -eq 'Idle' -or [int]$p.IDProcess -eq $PID) { continue }
            $h[[int]$p.IDProcess] = [pscustomobject]@{
                Name = ($p.Name -replace '#\d+$', '')
                T    = [double]$p.PercentProcessorTime
                Ts   = [double]$p.Timestamp_Sys100NS
            }
        }
    } catch { Write-Verbose 'Could not read per-process CPU counters.' }
    return $h
}

function Measure-BackgroundCpu {
    $cores = [Environment]::ProcessorCount
    $p0 = Get-ProcRaw
    try { $prev = Get-CpuRaw } catch { return $null }
    $busy = @(); $dpcMax = @(); $dpcAvg = @()
    for ($i = 0; $i -lt $CpuSlices; $i++) {
        Start-Sleep -Milliseconds $CpuSliceMs
        try { $cur = Get-CpuRaw } catch { return $null }
        $b = @(); $d = @()
        foreach ($k in $prev.Keys) {
            if (-not $cur.ContainsKey($k)) { continue }
            $dt = $cur[$k].Ts - $prev[$k].Ts
            if ($dt -le 0) { continue }
            $b += [math]::Min(100, [math]::Max(0, 100 * (1 - ($cur[$k].Idle - $prev[$k].Idle) / $dt)))
            $d += [math]::Min(100, [math]::Max(0, 100 * ($cur[$k].Dpc - $prev[$k].Dpc) / $dt))
        }
        if ($b.Count) {
            $busy   += ($b | Measure-Object -Average).Average
            $dpcMax += ($d | Measure-Object -Maximum).Maximum     # driver latency piles up on one core
            $dpcAvg += ($d | Measure-Object -Average).Average
        }
        $prev = $cur
    }
    $p1 = Get-ProcRaw
    if ($busy.Count -eq 0) { return $null }

    # top background processes over the same window, same-name processes summed
    $byName = @{}
    foreach ($id in $p1.Keys) {
        if (-not $p0.ContainsKey($id)) { continue }
        $dts = $p1[$id].Ts - $p0[$id].Ts
        $dt  = $p1[$id].T - $p0[$id].T
        if ($dts -le 0 -or $dt -le 0) { continue }
        $pct = $dt / $dts / $cores * 100
        $n = $p1[$id].Name
        if ($byName.ContainsKey($n)) { $byName[$n] += $pct } else { $byName[$n] = $pct }
    }
    $top = @($byName.GetEnumerator() | ForEach-Object {
            [pscustomobject]@{ Name = $_.Key; Pct = [math]::Round($_.Value, 1) } } |
        Where-Object { $_.Pct -ge 0.5 } | Sort-Object Pct -Descending | Select-Object -First 3)

    $med = Get-Median $busy
    return [pscustomobject]@{
        Busy   = [math]::Round($med, 1)
        Cores  = [math]::Round($med / 100 * $cores, 1)
        DpcMax = [math]::Round((Get-Median $dpcMax), 2)
        DpcAvg = [math]::Round((Get-Median $dpcAvg), 2)
        Top    = $top
    }
}

# ---------- Refresh rate per monitor, current vs highest at the current resolution ----------
function Get-DisplayRates {
    try {
        if (-not ('WinOmaScan.Disp' -as [type])) {
            Add-Type -Namespace WinOmaScan -Name Disp -ErrorAction Stop -MemberDefinition @'
[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
public struct DISPLAY_DEVICE {
    public int cb;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]  public string DeviceName;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
    public int StateFlags;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
}
[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
public struct DEVMODE {
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
    public short dmSpecVersion; public short dmDriverVersion; public short dmSize; public short dmDriverExtra;
    public int dmFields; public int dmPositionX; public int dmPositionY;
    public int dmDisplayOrientation; public int dmDisplayFixedOutput;
    public short dmColor; public short dmDuplex; public short dmYResolution; public short dmTTOption; public short dmCollate;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
    public short dmLogPixels; public int dmBitsPerPel; public int dmPelsWidth; public int dmPelsHeight;
    public int dmDisplayFlags; public int dmDisplayFrequency;
    public int dmICMMethod; public int dmICMIntent; public int dmMediaType; public int dmDitherType;
    public int dmReserved1; public int dmReserved2; public int dmPanningWidth; public int dmPanningHeight;
}
[DllImport("user32.dll", CharSet = CharSet.Unicode)]
public static extern bool EnumDisplayDevices(string lpDevice, uint iDevNum, ref DISPLAY_DEVICE lpDisplayDevice, uint dwFlags);
[DllImport("user32.dll", CharSet = CharSet.Unicode)]
public static extern bool EnumDisplaySettings(string deviceName, int modeNum, ref DEVMODE devMode);
'@
        }
    } catch { return $null }

    $out = @()
    for ($i = 0; $i -lt 16; $i++) {
        $dd = New-Object 'WinOmaScan.Disp+DISPLAY_DEVICE'
        $dd.cb = [Runtime.InteropServices.Marshal]::SizeOf($dd)
        if (-not [WinOmaScan.Disp]::EnumDisplayDevices([NullString]::Value, [uint32]$i, [ref]$dd, 0)) { break }
        if (($dd.StateFlags -band 1) -eq 0 -or ($dd.StateFlags -band 8)) { continue }
        $cur = New-Object 'WinOmaScan.Disp+DEVMODE'
        $cur.dmSize = [int16][Runtime.InteropServices.Marshal]::SizeOf($cur)
        if (-not [WinOmaScan.Disp]::EnumDisplaySettings($dd.DeviceName, -1, [ref]$cur)) { continue }
        if ($cur.dmDisplayFrequency -le 1) { continue }
        $max = $cur.dmDisplayFrequency
        for ($m = 0; $m -lt 5000; $m++) {
            $dm = New-Object 'WinOmaScan.Disp+DEVMODE'
            $dm.dmSize = $cur.dmSize
            if (-not [WinOmaScan.Disp]::EnumDisplaySettings($dd.DeviceName, $m, [ref]$dm)) { break }
            if ($dm.dmPelsWidth -eq $cur.dmPelsWidth -and $dm.dmPelsHeight -eq $cur.dmPelsHeight -and $dm.dmDisplayFrequency -gt $max) {
                $max = $dm.dmDisplayFrequency
            }
        }
        $out += [pscustomobject]@{ Cur = [int]$cur.dmDisplayFrequency; Max = [int]$max }
    }
    return $out
}

function Get-ActiveStartupCount {
    $disabledNames = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    $approvedPaths = @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'
    )
    foreach ($p in $approvedPaths) {
        if (Test-Path $p) {
            $props = Get-ItemProperty -LiteralPath $p
            foreach ($prop in $props.PSObject.Properties) {
                if ($prop.Name -notmatch '^PS' -and $prop.Value -is [byte[]] -and $prop.Value.Length -gt 0) {
                    if ($prop.Value[0] -notin @(2, 6)) { [void]$disabledNames.Add($prop.Name) }
                }
            }
        }
    }
    try { $allStartup = @(Get-CimInstance Win32_StartupCommand -ErrorAction Stop) } catch { return $null }
    $active = $allStartup | Where-Object {
        -not $disabledNames.Contains($_.Name) -and
        -not $disabledNames.Contains([System.IO.Path]::GetFileName(($_.Command -replace '"', '')))
    }
    return @($active).Count
}

# ================= Scoring =================
# -Kind Health / Tuning limits the score to one kind of check (see Get-Kind).
# -AfterTuneUp: a fixable open check is expected to be fixed with a realistic chance
# (80% for proven checks, 60% for situational ones). Calibrate with real before/after data.
function Get-Score {
    param($StateMap, [string]$Area = '', [string]$Kind = '', [switch]$AfterTuneUp)
    $max = 0.0
    $earned = 0.0
    foreach ($c in $Catalog) {
        if ($Area -and $c.Area -ne $Area) { continue }
        $s = $StateMap[$c.Id]
        if (-not $s -or $s.Status -eq 'SKIP') { continue }
        if ($Kind -and (Get-Kind $c $s.Status) -ne $Kind) { continue }
        $pts = switch ($s.Status) { 'OK' { $c.Weight } 'WARN' { [math]::Floor($c.Weight / 2) } default { 0 } }
        if ($AfterTuneUp -and $c.Fixable -and $s.Status -ne 'OK') {
            $p = if ($c.Evidence -eq 'proven') { 0.8 } else { 0.6 }
            $pts = $pts + ($c.Weight - $pts) * $p
        }
        $max += $c.Weight
        $earned += $pts
    }
    if ($max -eq 0) { return 100 }
    return [int][math]::Round($earned / $max * 100)
}

# Always wrap the result in @() at the call site: a single hashtable would otherwise be
# unrolled and .Count would count its keys.
function Get-OpenChecks {
    param($StateMap, [string]$Kind = '')
    @($Catalog | Where-Object {
        $s = $StateMap[$_.Id]
        $s -and ($s.Status -eq 'WARN' -or $s.Status -eq 'FAIL') -and (-not $Kind -or (Get-Kind $_ $s.Status) -eq $Kind)
    })
}

# ================= Scan code =================
# Check character (formats 2 and 3): Damm algorithm over GF(32), using the
# quasigroup r * d = 2r XOR d (polynomial x^5 + x^2 + 1). It detects every
# single wrong character and every swap of two neighbouring characters.
function Get-Gf32Double {
    param([int]$Value)
    $Value = $Value -shl 1
    if ($Value -band 32) { $Value = $Value -bxor 0x25 }
    return $Value
}

function Get-DammInterim {
    param([int[]]$Values)
    $r = 0
    foreach ($v in $Values) { $r = (Get-Gf32Double $r) -bxor $v }
    return $r
}

# Check character (format 1, v1.2.x): weighted sum mod 32. Kept only to decode old codes.
function Get-LegacyCheck {
    param([int[]]$Values)
    $sum = 0
    for ($i = 0; $i -lt $Values.Count; $i++) { $sum += $Values[$i] * ($i + 1) }
    return $sum % 32
}

function ConvertTo-ScanCode {
    param($StateMap, [int]$Score, [bool]$Laptop, [bool]$Vm)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append([Convert]::ToString($CodeFormat, 2).PadLeft(3, '0'))
    [void]$sb.Append($(if ($Laptop) { '1' } else { '0' }))
    [void]$sb.Append($(if ($Vm) { '1' } else { '0' }))
    [void]$sb.Append([Convert]::ToString([math]::Max(0, [math]::Min($Score, 127)), 2).PadLeft(7, '0'))
    foreach ($c in $Catalog) {
        $s = $StateMap[$c.Id]
        $pair = '11'
        if ($s) { $pair = switch ($s.Status) { 'OK' { '00' } 'WARN' { '01' } 'FAIL' { '10' } default { '11' } } }
        [void]$sb.Append($pair)
    }
    $bits = $sb.ToString()
    # pad with '1' so a check added in a later version decodes as N/A (11), never as OK (00)
    while ($bits.Length % 5 -ne 0) { $bits += '1' }

    $values = for ($i = 0; $i -lt $bits.Length; $i += 5) { [Convert]::ToInt32($bits.Substring($i, 5), 2) }
    $check  = Get-Gf32Double (Get-DammInterim $values)
    $chars  = -join (@($values) + $check | ForEach-Object { $B32[$_] })

    $groups = for ($i = 0; $i -lt $chars.Length; $i += 4) { $chars.Substring($i, [math]::Min(4, $chars.Length - $i)) }
    return 'WS-' + ($groups -join '-')
}

function ConvertFrom-ScanCode {
    param([string]$Code)
    $clean = $Code.ToUpper() -replace '^\s*WS', '' -replace '[^0-9A-Z]', ''
    $clean = $clean -replace 'O', '0' -replace '[IL]', '1'
    if ($clean.Length -lt 4) { return $null }

    $values = New-Object System.Collections.Generic.List[int]
    foreach ($ch in $clean.ToCharArray()) {
        $n = $B32.IndexOf($ch)
        if ($n -lt 0) { return $null }
        $values.Add($n)
    }
    $data   = $values.GetRange(0, $values.Count - 1).ToArray()
    $check  = $values[$values.Count - 1]
    $format = $data[0] -shr 2
    $valid  = if ($format -ge 2 -and $format -le 3) { (Get-DammInterim $values.ToArray()) -eq 0 }
              elseif ($format -eq 1)                { (Get-LegacyCheck $data) -eq $check }
              else                                  { $false }
    if (-not $valid) { return $null }

    $bits = -join ($data | ForEach-Object { [Convert]::ToString($_, 2).PadLeft(5, '0') })
    if ($bits.Length -lt 12) { return $null }

    $map = @{}
    $pos = 12
    foreach ($c in $Catalog) {
        if ($pos + 2 -gt $bits.Length) { break }
        $pair = $bits.Substring($pos, 2)
        $pos += 2
        $st = switch ($pair) { '00' { 'OK' } '01' { 'WARN' } '10' { 'FAIL' } default { 'SKIP' } }
        $map[$c.Id] = [pscustomobject]@{ Status = $st; Detail = '' }
    }
    return [pscustomobject]@{
        Format = $format
        Laptop = ($bits.Substring(3, 1) -eq '1')
        Vm     = ($bits.Substring(4, 1) -eq '1')
        Score  = [Convert]::ToInt32($bits.Substring(5, 7), 2)
        State  = $map
    }
}

# ================= Report blocks =================
function Show-Details {
    param($StateMap, [switch]$ShowInfo)
    if ($ShowInfo -and $Info.Count -gt 0) {
        Write-Section 'System'
        foreach ($i in $Info) { Write-CheckLine 'INFO' $i.Name $i.Detail }
    }
    foreach ($key in $Areas.Keys) {
        Write-Section $Areas[$key]
        foreach ($c in ($Catalog | Where-Object { $_.Area -eq $key })) {
            $s = $StateMap[$c.Id]
            if (-not $s) { Write-CheckLine 'SKIP' $c.Name 'Not checked'; continue }
            $detail = if ($s.Detail) { $s.Detail } else { '(' + $c.Evidence + ', ' + (Get-Kind $c $s.Status).ToLower() + ')' }
            Write-CheckLine $s.Status $c.Name $detail
        }
    }
}

function Show-Areas {
    param($StateMap)
    Write-Section 'Results by area'
    foreach ($key in $Areas.Keys) {
        $items = @($Catalog | Where-Object { $s = $StateMap[$_.Id]; $_.Area -eq $key -and $s -and $s.Status -ne 'SKIP' })
        if ($items.Count -eq 0) { continue }
        $pct  = Get-Score $StateMap -Area $key
        $open = @($items | Where-Object { $StateMap[$_.Id].Status -ne 'OK' }).Count
        $col  = Get-ScoreColor $pct
        $txt  = if ($open -eq 0) { 'optimized' } elseif ($open -eq 1) { '1 opportunity' } else { "$open opportunities" }
        Write-Host ('  ' + $Areas[$key].PadRight(22)) -ForegroundColor White -NoNewline
        Write-Bar $pct 20 $col
        Write-Host ('  ' + ("$pct%").PadLeft(4)) -ForegroundColor $col -NoNewline
        Write-Host ('   ' + $txt) -ForegroundColor DarkGray
    }
}

function Show-ScoreBlock {
    param($StateMap)
    $h  = Get-Score $StateMap -Kind 'Health'
    $t  = Get-Score $StateMap -Kind 'Tuning'
    $ha = Get-Score $StateMap -Kind 'Health' -AfterTuneUp
    $ta = Get-Score $StateMap -Kind 'Tuning' -AfterTuneUp
    $nt = @(Get-OpenChecks $StateMap 'Tuning').Count
    $hc = Get-ScoreColor $h
    Write-Host ''
    Write-Host '  PC HEALTH      ' -ForegroundColor Magenta -NoNewline
    Write-Bar $h 30 $hc
    Write-Host ("  $h/100  ") -ForegroundColor $hc -NoNewline
    Write-Host (Get-Grade $h) -ForegroundColor White
    Write-Host '  TUNING         ' -ForegroundColor Magenta -NoNewline
    Write-Bar $t 30 'Cyan'
    Write-Host ("  $t/100  ") -ForegroundColor Cyan -NoNewline
    if ($nt -gt 0) { Write-Host ("$nt Windows default(s) can be tuned") -ForegroundColor DarkGray }
    else           { Write-Host 'already tuned' -ForegroundColor DarkGray }
    if ($ha -gt $h -or $ta -gt $t) {
        Write-Host '  AFTER TUNE-UP  ' -ForegroundColor Magenta -NoNewline
        Write-Host ("health ~$ha   tuning ~$ta") -ForegroundColor Green -NoNewline
        Write-Host '   (estimate, not a promise)' -ForegroundColor DarkGray
    }
    Write-Host ''
}

function Show-Fixes {
    param($StateMap)
    $list = @(@(Get-OpenChecks $StateMap) | Sort-Object -Property @{
        Expression = {
            $st = $StateMap[$_.Id].Status
            $w  = if ($st -eq 'FAIL') { $_.Weight } else { $_.Weight / 2 }
            if ((Get-Kind $_ $st) -eq 'Health') { $w + 100 } else { $w }
        }
        Descending = $true
    })
    if ($list.Count -eq 0) { Write-Prompt 'No fixes needed. This PC is in great shape.' 'Green'; return }
    Write-Prompt 'Fixes, real problems first:' 'White'
    $i = 1
    foreach ($c in $list) {
        $st  = $StateMap[$c.Id].Status
        $col = if ($st -eq 'FAIL') { 'Red' } else { 'Yellow' }
        $tag = if ($c.UserFix) { '  [you can fix]' }
               elseif (-not $c.Fixable) { '  [hardware/BIOS]' }
               elseif ((Get-Kind $c $st) -eq 'Tuning') { '  [tuning]' }
               else { '' }
        Write-Host ('    ' + "$i.".PadRight(4)) -ForegroundColor Magenta -NoNewline
        Write-Host ($st.PadRight(5)) -ForegroundColor $col -NoNewline
        Write-Host $c.Fix -ForegroundColor Gray -NoNewline
        Write-Host $tag -ForegroundColor DarkGray
        $i++
    }
}

function Exit-Scan {
    if (-not $NoPause) {
        Write-Host ''
        Write-Host '  Press any key to exit...' -ForegroundColor DarkGray
        try { $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown') } catch { Write-Verbose 'No interactive console, exiting without waiting.' }
    }
}

# ================= Decode mode =================
if ($Decode) {
    Show-Banner 'decode'
    $r = ConvertFrom-ScanCode $Decode
    if (-not $r) {
        Write-Prompt 'Invalid or mistyped scan code. Ask the customer to copy it again.' 'Red'
        Exit-Scan
        return
    }
    $form = if ($r.Laptop) { 'Laptop' } else { 'Desktop' }
    if ($r.Vm) { $form += ' (virtual machine)' }
    if ($r.Format -lt 3 -and $r.State['Processes']) { $r.State['Processes'].Detail = 'old code: running process count, not CPU load' }
    Write-Prompt ("Scan code " + $Decode.ToUpper() + "  -  " + $form + "  -  format " + $r.Format) 'White'
    Show-Details $r.State
    Show-Areas $r.State
    Show-ScoreBlock $r.State
    Show-Fixes $r.State
    Exit-Scan
    return
}

# ================= Scan =================
Show-Banner $(if ($Technician) { 'technician mode' } else { 'free PC performance check' })
Write-Prompt 'Read-only scan. Nothing on this PC is changed or sent anywhere.' 'White'
if ($Technician -and -not $IsAdmin) { Write-Prompt 'Not running as administrator: the timer check is skipped.' 'Yellow' }
Write-Host ''

$os  = Get-CimInstance Win32_OperatingSystem
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$cs  = Get-CimInstance Win32_ComputerSystem
$gpuList = @(Get-CimInstance Win32_VideoController |
             Where-Object { $_.Name -notmatch 'Microsoft|Basic Display|Remote|Virtual|Parsec|Meta|Citrix|VMware|VirtualBox|Hyper-V' })
$gpu = $gpuList | Sort-Object -Property @{ Expression = { Get-GpuRank $_.Name }; Descending = $true } | Select-Object -First 1
$laptopTypes = 8,9,10,11,12,14,18,21,30,31,32
$IsLaptop = [bool]((Get-CimInstance Win32_SystemEnclosure).ChassisTypes | Where-Object { $laptopTypes -contains $_ })
$IsVM = [bool](($cs.Model -match 'Virtual|VMware|VirtualBox|KVM|QEMU|HVM|Parallels') -or
               ($cs.Manufacturer -match 'VMware|QEMU|Xen|innotek|Parallels'))
$build = if ($os) { [int]$os.BuildNumber } else { 0 }
$OnBattery = $false
$uptimeMin = if ($os -and $os.LastBootUpTime) { ((Get-Date) - $os.LastBootUpTime).TotalMinutes } else { $null }

# ---------- System (info only) ----------
Start-Area 'system'
Add-Info 'Windows'     ($(if ($os) { "{0} (build {1})" -f ($os.Caption -replace 'Microsoft ', ''), $os.BuildNumber } else { 'Unknown' }))
Add-Info 'CPU'         ($(if ($cpu -and $cpu.Name) { "{0} ({1} threads)" -f $cpu.Name.Trim(), [Environment]::ProcessorCount } else { 'Unknown' }))
Add-Info 'Memory'      ($(if ($cs -and $cs.TotalPhysicalMemory) { "{0} GB" -f [math]::Round($cs.TotalPhysicalMemory / 1GB) } else { 'Unknown' }))
Add-Info 'GPU'         ($(if ($gpuList.Count) { ($gpuList | ForEach-Object { $_.Name }) -join ' + ' } else { 'Not detected' }))
Add-Info 'Form factor' ($(if ($IsLaptop) { 'Laptop' } else { 'Desktop' }))
if ($IsVM) { Add-Info 'Environment' 'Virtual machine - GPU, display and memory checks skipped' }
$hvci = Get-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' 'Enabled'
Add-Info 'Memory Integrity' ($(if ($hvci -eq 1) { 'On (security, never scored)' } else { 'Off' }))

# ---------- Power and boot ----------
Start-Area $Areas['Power']
$scheme   = (powercfg /getactivescheme) -join ' '
$planGuid = if ($scheme -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') { $Matches[1].ToLower() } else { '' }
$planName = if ($scheme -match '\(([^)]+)\)') { $Matches[1] } else { 'Unknown' }
$saver    = 'a1841308-3541-4fab-bc81-f71556f20b4a'
$balanced = '381b4222-f694-41f0-9685-ff5bb260df2e'
if     (-not $planGuid)                              { Set-Result 'PowerPlan' 'SKIP' 'Could not read the active power plan' }
elseif ($planGuid -eq $saver -and -not $IsLaptop)    { Set-Result 'PowerPlan' 'FAIL' $planName }
elseif ($planGuid -eq $saver)                        { Set-Result 'PowerPlan' 'WARN' $planName }
elseif ($planGuid -eq $balanced -and -not $IsLaptop) { Set-Result 'PowerPlan' 'WARN' $planName }
else                                                 { Set-Result 'PowerPlan' 'OK'   $planName }

if ($IsLaptop) {
    Set-Result 'PowerThrottle' 'SKIP' 'Laptop - kept on for battery life'
    $bat = Get-CimInstance Win32_Battery | Select-Object -First 1
    if ($bat) {
        $OnBattery = ($bat.BatteryStatus -eq 1)
        $src = if ($OnBattery) { 'On battery' } else { 'Plugged in' }
        Add-Info 'Power source' ("$src, $($bat.EstimatedChargeRemaining)% charge")
    }
} else {
    $pt = Get-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling' 'PowerThrottlingOff'
    if ($pt -eq 1) { Set-Result 'PowerThrottle' 'OK' 'Off' } else { Set-Result 'PowerThrottle' 'WARN' 'On (Windows default)' }
}

if ($planGuid) {
    $usbSub  = '2a737441-1930-4402-8d77-b2bebba308a3'
    $usbSet  = '48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
    $usb = Get-Reg "HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes\$planGuid\$usbSub\$usbSet" 'ACSettingIndex'
    if ($null -eq $usb) { $usb = Get-Reg "HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerSettings\$usbSub\$usbSet\DefaultPowerSchemeValues\$planGuid" 'ACSettingIndex' }
    if ($usb -eq 0) { Set-Result 'UsbSuspend' 'OK' 'Off while plugged in' } else { Set-Result 'UsbSuspend' 'WARN' 'On while plugged in' }
}

$hiber = Get-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled'
if ($hiber -eq 1) { Set-Result 'FastStartup' 'WARN' 'On - shutdown does not fully reset Windows' } else { Set-Result 'FastStartup' 'OK' 'Off' }

# ---------- Gaming and display ----------
Start-Area $Areas['Gaming']
$gameMode = Get-Reg 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled'
if ($gameMode -eq 0) { Set-Result 'GameMode' 'WARN' 'Off' } else { Set-Result 'GameMode' 'OK' 'On' }

$histCap = Get-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'HistoricalCaptureEnabled'
$dvr     = Get-Reg 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled'
if     ($histCap -eq 1) { Set-Result 'GameDvr' 'FAIL' 'Always recording in the background' }
elseif ($dvr -eq 1)     { Set-Result 'GameDvr' 'WARN' 'Game Bar capture is on' }
else                    { Set-Result 'GameDvr' 'OK'   'Off' }

if ($IsVM) {
    Set-Result 'Hags' 'SKIP' 'Virtual machine'
    Set-Result 'RefreshRate' 'SKIP' 'Virtual machine'
} else {
    $hags = Get-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode'
    if     ($hags -eq 2) { Set-Result 'Hags' 'OK'   'On' }
    elseif ($hags -eq 1) { Set-Result 'Hags' 'WARN' 'Off' }
    else                 { Set-Result 'Hags' 'SKIP' 'Default or not supported' }

    $rates = @(Get-DisplayRates)
    if ($rates.Count -gt 0) {
        $rank = 0; $rrStatus = 'OK'
        $txt  = ($rates | ForEach-Object { "$($_.Cur)/$($_.Max) Hz" }) -join ', '
        foreach ($d in $rates) {
            $s = if     ($d.Max -ge 100 -and $d.Cur -le 60)            { 'FAIL' }
                 elseif ($d.Max -ge 100 -and $d.Cur -lt ($d.Max - 5)) { 'WARN' }
                 else                                                 { 'OK' }
            $r = @{ OK = 0; WARN = 1; FAIL = 2 }[$s]
            if ($r -gt $rank) { $rank = $r; $rrStatus = $s }
        }
        if ($OnBattery -and $rrStatus -eq 'FAIL') { $rrStatus = 'WARN'; $txt += ' - on battery, may be the power-saving setting' }
        Set-Result 'RefreshRate' $rrStatus ("current/max: " + $txt)
    } else {
        Set-Result 'RefreshRate' 'SKIP' 'Could not read display modes'
    }
}

$mouseSpeed = Get-Reg 'HKCU:\Control Panel\Mouse' 'MouseSpeed'
if ($mouseSpeed -eq '1') { Set-Result 'MouseAccel' 'WARN' 'Enhance pointer precision is on' } else { Set-Result 'MouseAccel' 'OK' 'Off' }

$vfx    = Get-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' 'VisualFXSetting'
$transp = Get-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency'
if ($vfx -eq 2 -or ($vfx -eq 3 -and $transp -eq 0)) { Set-Result 'VisualFx' 'OK' 'Tuned' }
else { Set-Result 'VisualFx' 'WARN' 'Windows default animations and transparency' }

# ---------- Background load ----------
Start-Area $Areas['Background']
Add-Info 'Processes' ("{0} running (info only, not scored)" -f @(Get-Process).Count)
if ($null -ne $uptimeMin -and $uptimeMin -lt $BootGraceMin) {
    Set-Result 'Processes' 'SKIP' 'Windows is still starting up - run the scan again in a few minutes'
    Set-Result 'Dpc'       'SKIP' 'Windows is still starting up'
} else {
    Write-Prompt 'Measuring background CPU for 10 seconds - please leave the PC idle...' 'DarkGray'
    $cpuLoad = Measure-BackgroundCpu
    if ($null -eq $cpuLoad) {
        Set-Result 'Processes' 'SKIP' 'Could not read CPU counters'
        Set-Result 'Dpc'       'SKIP' 'Could not read CPU counters'
    } else {
        $TopCpu = @($cpuLoad.Top)
        $topTxt = if ($TopCpu.Count) { '; top: ' + (($TopCpu | ForEach-Object { "$($_.Name) $($_.Pct)%" }) -join ', ') } else { '' }
        $cpuTxt = "{0}% (~{1} cores busy) while idle{2}" -f $cpuLoad.Busy, $cpuLoad.Cores, $topTxt
        if     ($cpuLoad.Busy -le 15 -and $cpuLoad.Cores -le 1.5) { Set-Result 'Processes' 'OK'   $cpuTxt }
        elseif ($cpuLoad.Busy -le 30 -and $cpuLoad.Cores -le 3)   { Set-Result 'Processes' 'WARN' $cpuTxt }
        else                                                      { Set-Result 'Processes' 'FAIL' $cpuTxt }

        # judged on the busiest core: driver latency piles up on one core and an average hides it
        $dpcTxt = "busiest core $($cpuLoad.DpcMax)% (average $($cpuLoad.DpcAvg)%)"
        if     ($cpuLoad.DpcMax -le 3) { Set-Result 'Dpc' 'OK'   $dpcTxt }
        elseif ($cpuLoad.DpcMax -le 8) { Set-Result 'Dpc' 'WARN' $dpcTxt }
        else                           { Set-Result 'Dpc' 'FAIL' $dpcTxt }
    }
}

$startup = Get-ActiveStartupCount
if     ($null -eq $startup) { Set-Result 'Startup' 'SKIP' 'Could not read startup apps' }
elseif ($startup -le 3)     { Set-Result 'Startup' 'OK'   "$startup active at boot" }
elseif ($startup -le 8)     { Set-Result 'Startup' 'WARN' "$startup active at boot" }
else                        { Set-Result 'Startup' 'FAIL' "$startup active at boot" }

if ($os -and $os.TotalVisibleMemorySize -gt 0 -and $null -ne $os.FreePhysicalMemory) {
    $usedPct = [math]::Round((1 - $os.FreePhysicalMemory / $os.TotalVisibleMemorySize) * 100)
    if     ($usedPct -le 50) { Set-Result 'RamUse' 'OK'   "$usedPct% right now" }
    elseif ($usedPct -le 75) { Set-Result 'RamUse' 'WARN' "$usedPct% right now" }
    else                     { Set-Result 'RamUse' 'FAIL' "$usedPct% right now" }
} else {
    Set-Result 'RamUse' 'SKIP' 'Could not read memory usage'
}

$bloatList = @(
    'Microsoft.BingNews', 'Microsoft.BingWeather', 'Microsoft.BingSearch', 'Clipchamp.Clipchamp',
    'MicrosoftTeams', 'MSTeams', 'Microsoft.GetHelp', 'Microsoft.Getstarted',
    'Microsoft.MicrosoftSolitaireCollection', 'Microsoft.People', 'Microsoft.WindowsFeedbackHub',
    'Microsoft.ZuneMusic', 'Microsoft.ZuneVideo', 'Microsoft.YourPhone', 'Microsoft.Copilot',
    'Microsoft.MicrosoftOfficeHub', 'Microsoft.549981C3F5F10', 'Microsoft.Todos',
    'Microsoft.PowerAutomateDesktop', 'Microsoft.WindowsMaps', 'Microsoft.MixedReality.Portal',
    'Microsoft.SkypeApp', 'Microsoft.OutlookForWindows', 'Microsoft.Windows.DevHome'
)
$bloat = $null
try { $bloat = @(Get-AppxPackage -ErrorAction Stop | Where-Object { $bloatList -contains $_.Name }).Count } catch { $bloat = $null }
if     ($null -eq $bloat) { Set-Result 'Bloat' 'SKIP' 'Could not read installed apps' }
elseif ($bloat -le 2) { Set-Result 'Bloat' 'OK'   "$bloat found" }
elseif ($bloat -le 6) { Set-Result 'Bloat' 'WARN' "$bloat found" }
else                  { Set-Result 'Bloat' 'FAIL' "$bloat found" }

$bgPolicy = Get-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy' 'LetAppsRunInBackground'
if ($bgPolicy -eq 2) {
    Set-Result 'BgApps' 'OK' 'Blocked by policy'
} elseif ($build -ge 22000) {
    Set-Result 'BgApps' 'SKIP' 'Windows 11 manages this per app'
} else {
    $bgApps = Get-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' 'GlobalUserDisabled'
    if ($bgApps -eq 1) { Set-Result 'BgApps' 'OK' 'Blocked' } else { Set-Result 'BgApps' 'WARN' 'Allowed for all apps' }
}

$diag = Get-Service -Name DiagTrack
if ($diag -and $diag.Status -eq 'Running') { Set-Result 'Telemetry' 'WARN' 'DiagTrack is running (Windows default)' } else { Set-Result 'Telemetry' 'OK' 'Not running' }

$sysDisk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'"
if ($sysDisk -and $sysDisk.Size) {
    $freePct = [math]::Round($sysDisk.FreeSpace / $sysDisk.Size * 100)
    $diskTxt = "$freePct% free ({0} GB)" -f [math]::Round($sysDisk.FreeSpace / 1GB)
    if     ($freePct -ge 20) { Set-Result 'Disk' 'OK'   $diskTxt }
    elseif ($freePct -ge 10) { Set-Result 'Disk' 'WARN' $diskTxt }
    else                     { Set-Result 'Disk' 'FAIL' $diskTxt }
}

# ---------- Hardware and drivers ----------
Start-Area $Areas['Hardware']
if ($IsVM) {
    foreach ($id in 'RamChannels', 'RamSpeed', 'GpuDriver', 'GpuMsi') { Set-Result $id 'SKIP' 'Virtual machine' }
} else {
    $dimms = @(Get-CimInstance Win32_PhysicalMemory)
    if ($dimms.Count -gt 0) {
        $ramSpeed = [int]$dimms[0].ConfiguredClockSpeed
        $ramType  = [int]$dimms[0].SMBIOSMemoryType
        Add-Info 'Memory setup' (($dimms | ForEach-Object { "$($_.DeviceLocator)" }) -join ', ')

        # Soldered LPDDR3/4/5 (SMBIOS type 29/30/35) or non-DIMM/SODIMM memory is multi-channel by design
        # and often shows up as one module. FormFactor 0 (unknown) is still checked normally.
        $soldered = [bool]($dimms | Where-Object {
            @(29, 30, 35) -contains [int]$_.SMBIOSMemoryType -or
            @(0, 8, 12) -notcontains [int]$_.FormFactor
        })
        $n       = $dimms.Count
        $keys    = @($dimms | ForEach-Object { Get-ChannelKey $_ })
        $known   = @($keys | Where-Object { $_ })
        $chCount = @($known | Select-Object -Unique).Count
        $single  = if ($IsLaptop) { 'WARN' } else { 'FAIL' }
        if ($soldered) {
            Set-Result 'RamChannels' 'SKIP' 'Soldered LPDDR memory (multi-channel by design)'
        } elseif ($known.Count -eq $n) {
            if     ($chCount -ge 2) { Set-Result 'RamChannels' 'OK'    "$n module(s) in $chCount channels" }
            elseif ($n -eq 1)       { Set-Result 'RamChannels' $single 'Single module - single-channel memory' }
            else                    { Set-Result 'RamChannels' 'WARN'  "$n modules share one channel - check the slot layout" }
        } else {
            if ($n -eq 1) { Set-Result 'RamChannels' $single 'Single module - single-channel memory' }
            else          { Set-Result 'RamChannels' 'OK'    "$n modules (channel layout not reported)" }
        }

        if ($IsLaptop) {
            Set-Result 'RamSpeed' 'SKIP' "Laptop ($ramSpeed MT/s)"
        } else {
            $baseSpeed = if ($ramType -eq 34) { 4800 } elseif ($ramType -eq 26) { 2400 } else { 0 }
            if ($baseSpeed -gt 0 -and $ramSpeed -gt 0) {
                if ($ramSpeed -le $baseSpeed) { Set-Result 'RamSpeed' 'WARN' "$ramSpeed MT/s - likely base speed (XMP/EXPO off?)" }
                else                          { Set-Result 'RamSpeed' 'OK'   "$ramSpeed MT/s" }
            }
        }
    }

    if ($gpu -and $gpu.DriverDate) {
        $age    = [int]((Get-Date) - $gpu.DriverDate).TotalDays
        $drvTxt = "$age days old (v$($gpu.DriverVersion), $($gpu.Name))"
        if     ($age -le 180) { Set-Result 'GpuDriver' 'OK'   $drvTxt }
        elseif ($age -le 365) { Set-Result 'GpuDriver' 'WARN' $drvTxt }
        else                  { Set-Result 'GpuDriver' 'FAIL' $drvTxt }
    }

    $msiStatus = $null
    $msiDetail = ''
    $displays = Get-PnpDevice -Class Display -PresentOnly | Where-Object {
        $_.InstanceId -like 'PCI\*' -and $_.FriendlyName -notmatch 'Basic Display|Hyper-V|VMware|VirtualBox'
    }
    foreach ($dev in $displays) {
        if ((Get-GpuRank $dev.FriendlyName) -lt 2) { continue }
        $msiPath = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($dev.InstanceId)\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
        $gpuName = ($dev.FriendlyName -replace '\(R\)|\(TM\)', '').Trim()
        $v = Get-Reg $msiPath 'MSISupported'
        if ($v -eq 0) {
            $msiStatus = 'WARN'; $msiDetail = "Off (set to 0) - $gpuName"
        } elseif ($v -eq 1 -and $msiStatus -ne 'WARN') {
            $msiStatus = 'OK'; $msiDetail = "On - $gpuName"
        } elseif (-not $msiStatus) {
            $msiStatus = 'SKIP'; $msiDetail = "Driver default - $gpuName"
        }
    }
    if ($msiStatus) { Set-Result 'GpuMsi' $msiStatus $msiDetail }
    else            { Set-Result 'GpuMsi' 'SKIP' 'Integrated GPU only' }
}

if ($null -ne $uptimeMin) {
    $uptimeDays = [math]::Round($uptimeMin / 1440, 1)
    if     ($uptimeDays -le 3) { Set-Result 'Uptime' 'OK'   "$uptimeDays days" }
    elseif ($uptimeDays -le 7 -or $IsLaptop) {
        $note = if ($IsLaptop -and $uptimeDays -gt 7) { ' (laptops that sleep often run long)' } else { '' }
        Set-Result 'Uptime' 'WARN' "$uptimeDays days$note"
    }
    else { Set-Result 'Uptime' 'FAIL' "$uptimeDays days" }
} else {
    Set-Result 'Uptime' 'SKIP' 'Could not read the last boot time'
}

$pending = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
           (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
if ($pending) { Set-Result 'PendingRestart' 'WARN' 'Restart needed to finish updates' } else { Set-Result 'PendingRestart' 'OK' 'None' }

if ($IsAdmin) {
    $bcd = (bcdedit /enum '{current}') -join "`n"
    if     ($LASTEXITCODE -ne 0 -or -not $bcd)    { Set-Result 'Timer' 'SKIP' 'Could not read boot settings' }
    elseif ($bcd -match 'useplatformclock\s+Yes') { Set-Result 'Timer' 'WARN' 'HPET forced on (useplatformclock)' }
    else                                           { Set-Result 'Timer' 'OK'   'Windows default' }
} else {
    Set-Result 'Timer' 'SKIP' 'Needs administrator'
}

# ================= Results =================
$health    = Get-Score $State -Kind 'Health'
$tuning    = Get-Score $State -Kind 'Tuning'
$openH     = @(Get-OpenChecks $State 'Health')
$openT     = @(Get-OpenChecks $State 'Tuning')
$failH     = @($openH | Where-Object { $State[$_.Id].Status -eq 'FAIL' }).Count
$warnH     = $openH.Count - $failH
$fixT      = @($openT | Where-Object { $_.Fixable }).Count
$scanCode  = ConvertTo-ScanCode $State $health $IsLaptop $IsVM

if ($Technician) {
    Show-Details $State -ShowInfo
}
Show-Areas $State
Show-ScoreBlock $State

if ($Technician) {
    Show-Fixes $State
    Write-Host ''
    Write-Prompt ("Scan code: $scanCode") 'Cyan'
} else {
    if ($failH -gt 0) {
        $w = if ($failH -eq 1) { 'problem' } else { 'problems' }
        Write-Prompt ("Health: $failH $w worth fixing.") 'White'
    }
    if ($warnH -gt 0) {
        $w = if ($warnH -eq 1) { 'thing' } else { 'things' }
        Write-Prompt ("Health: $warnH $w worth a look.") 'Gray'
    }
    if ($failH -eq 0 -and $warnH -eq 0) {
        Write-Prompt 'Health: no problems found.' 'Green'
    }
    if ($TopCpu.Count -gt 0 -and $State['Processes'] -and $State['Processes'].Status -ne 'OK') {
        Write-Prompt ('Using the CPU in the background: ' + (($TopCpu | ForEach-Object { "$($_.Name) ($($_.Pct)%)" }) -join ', ')) 'Yellow'
    }
    if ($openT.Count -gt 0) {
        Write-Prompt ("Tuning: $($openT.Count) Windows default(s) can be tuned, $fixT of them remotely.") 'White'
    } else {
        Write-Prompt 'Tuning: this PC is already well tuned.' 'Green'
    }
    Write-Host ''
    Write-Prompt 'Copying your scan code to the clipboard (this replaces what is on it now).' 'DarkGray'
    $copied = $false
    try { Set-Clipboard -Value $scanCode -ErrorAction Stop; $copied = $true } catch { $copied = $false }
    Write-Host ''
    Write-Host '  YOUR SCAN CODE   ' -ForegroundColor Magenta -NoNewline
    Write-Host $scanCode -ForegroundColor White -NoNewline
    if ($copied) { Write-Host '   (copied)' -ForegroundColor DarkGray } else { Write-Host '   (copy failed - select and copy it by hand)' -ForegroundColor DarkGray }
    Write-Host ''
    Write-Prompt ("Send this code to $Contact for your full report.") 'Cyan'
    Write-Prompt ("Remote tune-ups: $Website") 'Cyan'
}

# ================= JSON report (technician only) =================
if ($Json -and $Technician) {
    $logDir = Join-Path $env:ProgramData 'WinOma\Logs'
    New-Item -ItemType Directory -Path $logDir -Force | Out-Null
    $file = Join-Path $logDir ("scan-{0}.json" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    $checks = foreach ($c in $Catalog) {
        $s = $State[$c.Id]
        $st = if ($s) { $s.Status } else { 'SKIP' }
        [ordered]@{
            id       = $c.Id
            area     = $c.Area
            kind     = (Get-Kind $c $st)
            name     = $c.Name
            status   = $st
            detail   = $(if ($s) { $s.Detail } else { '' })
            evidence = $c.Evidence
            fixable  = $c.Fixable
            userFix  = [bool]$c.UserFix
            fix      = $c.Fix
        }
    }
    $report = [ordered]@{
        tool              = 'WinOma Scan'
        version           = $Version
        codeFormat        = $CodeFormat
        date              = (Get-Date).ToString('s')
        scanCode          = $scanCode
        health            = $health
        tuning            = $tuning
        healthAfterTuneUp = (Get-Score $State -Kind 'Health' -AfterTuneUp)
        tuningAfterTuneUp = (Get-Score $State -Kind 'Tuning' -AfterTuneUp)
        formFactor        = $(if ($IsLaptop) { 'Laptop' } else { 'Desktop' })
        onBattery         = $OnBattery
        virtual           = $IsVM
        topCpu            = $TopCpu
        system            = $Info
        checks            = $checks
    }
    $report | ConvertTo-Json -Depth 5 | Set-Content -Path $file -Encoding UTF8
    Write-Host ''
    if (Test-Path $file) { Write-Prompt 'Report saved to ProgramData\WinOma\Logs' 'Green' }
    else                 { Write-Prompt 'Could not save the report. Try running as administrator.' 'Yellow' }
}

Exit-Scan
