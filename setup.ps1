<#
  shelfhand — 可选的安装辅助

  Copyright (C) 2026 Notes-Hub-Sharing
  本程序是自由软件，依据 GNU GPL v3 或更新版本授权，不附带任何担保。详见 LICENSE。
  This program is free software under the GNU GPL v3 or later.
  It comes with ABSOLUTELY NO WARRANTY. See LICENSE.

  This program uses TMDB and the TMDB APIs but is not endorsed,
  certified, or otherwise approved by TMDB.

  ------------------------------------------------------------------
  这个脚本是**可选的**。仓库根目录的启动器双击就能用：

      Windows :  start-gui.vbs / start-web.vbs / start-tui.cmd / start-cli.cmd
      其它平台:  ./start-web.sh / ./start-tui.sh / ./start-cli.sh

  setup 只做四件事：
    1. 报告本机哪些界面能用、缺什么
    2. 检查根目录启动器是否齐全（Linux 上顺手补执行位）
    3. 没配置过就提示首次启动会自动进「设置」页
    4. 最后问一次要不要建快捷方式 —— **默认一个都不建**

  快捷方式按「界面 × 位置」逐个勾选，不做一股脑全建。
  ------------------------------------------------------------------

  用法：
      pwsh ./setup.ps1                                  交互
      pwsh ./setup.ps1 -Shortcuts web:start,gui:desktop  非交互指定
      pwsh ./setup.ps1 -Shortcuts none                   只检查，不建任何快捷方式
      pwsh ./setup.ps1 -Uninstall                        删掉本程序建过的快捷方式
      pwsh ./setup.ps1 -NoWsh                            额外生成不依赖 WSH 的 .cmd 启动器
#>
[CmdletBinding()]
param(
    # 逗号分隔的「界面:位置」，如 web:start,gui:desktop；none = 都不建。
    # 省略则进入交互勾选。
    [string]$Shortcuts,
    # 删掉本程序建过的快捷方式（只删自己建的，靠数据目录里的清单记账）
    [switch]$Uninstall,
    # WSH 被组策略禁用时，用 conhost --headless 的 .cmd 代替 .vbs
    [switch]$NoWsh,
    # 非交互：该问的都按默认走（默认 = 不建快捷方式）
    [switch]$Yes
)
$ErrorActionPreference = "Stop"

$repo = $PSScriptRoot
. (Join-Path $repo "src/intake-core.ps1")

$script:AppName = "shelfhand"
$script:TmdbNotice = "This program uses TMDB and the TMDB APIs but is not endorsed, certified, or otherwise approved by TMDB."

<#
  按**显示宽度**补齐，而不是按字符数。

  中日韩字符在终端里占两列，而 PowerShell 的 -f "{0,-30}" 是按字符数补的，
  所以「网页界面」（4 字符 / 8 列）和「图形界面 WinForms」（17 字符 / 21 列）
  会把后面的列顶得参差不齐。这个界面是中英混排的，必须自己算宽度。
#>
function Get-DisplayWidth([string]$s) {
    [int]$w = 0
    foreach ($ch in $s.ToCharArray()) {
        [int]$c = [int]$ch
        if (($c -ge 0x1100 -and $c -le 0x115F) -or ($c -ge 0x2E80 -and $c -le 0xA4CF) -or
            ($c -ge 0xAC00 -and $c -le 0xD7A3) -or ($c -ge 0xF900 -and $c -le 0xFAFF) -or
            ($c -ge 0xFE30 -and $c -le 0xFE6F) -or ($c -ge 0xFF00 -and $c -le 0xFF60) -or
            ($c -ge 0xFFE0 -and $c -le 0xFFE6)) { $w += 2 } else { $w += 1 }
    }
    $w
}
function PadDisp([string]$s, [int]$Width) {
    [int]$n = $Width - (Get-DisplayWidth $s)
    if ($n -gt 0) { $s + (" " * $n) } else { $s }
}

function Line([string]$c = "-") { Write-Host ("  " + ($c * 66)) -ForegroundColor DarkGray }
function Title([string]$t) { Write-Host ""; Line "="; Write-Host "  $t" -ForegroundColor Cyan; Line "="; }
function Ok([string]$m)   { Write-Host "  $m" -ForegroundColor Green }
function Warn([string]$m) { Write-Host "  $m" -ForegroundColor Yellow }
function Bad([string]$m)  { Write-Host "  $m" -ForegroundColor Red }
function Dim([string]$m)  { Write-Host "  $m" -ForegroundColor DarkGray }

# ============================ 界面清单 ============================
<#
  win / nix 指向仓库根目录的启动器；快捷方式一律指向它们，
  而不是直接指向 src 下的 .ps1 —— 启动器里有隐藏控制台、找 pwsh、
  拉 TUI 依赖这些逻辑，绕过去会退化。
#>
$UIS = @(
    @{ key = "web"; name = "网页界面";          win = "start-web.vbs"; nix = "start-web.sh"; icon = "icon-web"; term = $false
       comment = "浏览器里操作，全平台可用" }
    @{ key = "gui"; name = "图形界面 WinForms"; win = "start-gui.vbs"; nix = $null;          icon = "icon-gui"; term = $false
       comment = "原生窗口，仅 Windows" }
    @{ key = "tui"; name = "终端图形界面 TUI";  win = "start-tui.cmd"; nix = "start-tui.sh"; icon = "icon-tui"; term = $true
       comment = "全屏终端界面，适合 SSH" }
    @{ key = "cli"; name = "命令行界面 CLI";    win = "start-cli.cmd"; nix = "start-cli.sh"; icon = "icon-cli"; term = $true
       comment = "菜单式，零额外依赖" }
)
$LOCS = @(
    @{ key = "start";   name = if ($script:PlatIsWin) { "开始菜单" } else { "应用菜单" } }
    @{ key = "desktop"; name = "桌面" }
)

<#
  找 PowerShell 7（TUI 需要）。

  ⚠ 不要写成 `Join-Path $PSHOME (if (...) { "a" } else { "b" })`。
  那种「把 if 当表达式放进命令参数位置」的写法 **Windows PowerShell 5.1 的
  解析器接受，PowerShell 7 不接受** —— PS7 会把 `(if ...)` 当成调用一个叫
  `if` 的命令，运行时报「The term 'if' is not recognized」。
  于是整个脚本在 Linux/macOS（只有 PS7）上直接崩，而 5.1 上语法检查全绿。
  要么先赋值给变量，要么用 $( )。
#>
function Find-Pwsh {
    if ($PSVersionTable.PSVersion.Major -ge 6) {
        $exe = if ($script:PlatIsWin) { "pwsh.exe" } else { "pwsh" }
        return (Join-Path $PSHOME $exe)
    }
    $cands = if ($script:PlatIsWin) {
        @("$env:ProgramFiles\PowerShell\7\pwsh.exe", "$env:LOCALAPPDATA\Microsoft\WindowsApps\pwsh.exe")
    } else {
        @("/usr/bin/pwsh", "/opt/microsoft/powershell/7/pwsh", (Join-Path $HOME ".local/bin/pwsh"))
    }
    foreach ($c in $cands) { if (Test-Path -LiteralPath $c) { return $c } }
    $g = Get-Command pwsh -ErrorAction SilentlyContinue
    if ($g) { return $g.Source }
    $null
}

# 某个界面在本机可不可用 -> @{ ok; why }
function Test-UiAvailable($Ui) {
    $launcher = if ($script:PlatIsWin) { $Ui.win } else { $Ui.nix }
    if (-not $launcher) { return @{ ok = $false; why = "只支持 Windows" } }
    if (-not (Test-Path -LiteralPath (Join-Path $repo $launcher))) {
        return @{ ok = $false; why = "缺启动器 $launcher（从 git 恢复一下）" }
    }
    if ($Ui.key -eq "tui") {
        if (-not (Find-Pwsh)) { return @{ ok = $false; why = "缺 PowerShell 7" } }
    }
    @{ ok = $true; why = "" }
}

# ============================ 快捷方式记账 ============================
# 只删自己建的：把建过的路径记在数据目录的清单里
function Get-ManifestPath { Join-Path (Get-DataDir) "shortcuts.json" }
function Get-Manifest {
    $p = Get-ManifestPath
    if (-not (Test-Path -LiteralPath $p)) { return @() }
    try { @((Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json)) } catch { @() }
}
function Add-ToManifest([string]$Path) {
    $all = @(Get-Manifest | Where-Object { $_ -and $_ -ne $Path })
    $all += $Path
    ([object[]]$all) | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Get-ManifestPath) -Encoding UTF8
}

function Get-LocationDir([string]$LocKey) {
    # 测试钩子：让自动化测试往沙箱里建，不动使用者真实的开始菜单和桌面。
    # 正常使用不需要设这两个环境变量。
    $ov = if ($LocKey -eq "start") { $env:SHELFHAND_START_DIR } else { $env:SHELFHAND_DESKTOP_DIR }
    if ($ov) { return $ov }

    if ($script:PlatIsWin) {
        if ($LocKey -eq "start") {
            Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\shelfhand"
        } else {
            [Environment]::GetFolderPath('Desktop')
        }
    } else {
        if ($LocKey -eq "start") {
            Join-Path $HOME ".local/share/applications"
        } else {
            # 尊重 XDG 的桌面目录设置（有些发行版不是 ~/Desktop）
            $d = $null
            try { $d = (& xdg-user-dir DESKTOP 2>$null) } catch { }
            if ($d -and (Test-Path -LiteralPath $d)) { $d } else { Join-Path $HOME "Desktop" }
        }
    }
}

function New-WinShortcut($Ui, [string]$LocKey) {
    $dir = Get-LocationDir $LocKey
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $lnk = Join-Path $dir "$($script:AppName) $($Ui.name).lnk"
    $launcher = Join-Path $repo $Ui.win
    $sh = New-Object -ComObject WScript.Shell
    $s = $sh.CreateShortcut($lnk)
    if ($Ui.win -like "*.vbs") {
        # 显式走 wscript.exe，不依赖 .vbs 的文件关联（可能被别的程序抢走）
        $s.TargetPath = Join-Path $env:WINDIR "System32\wscript.exe"
        $s.Arguments  = "//nologo `"$launcher`""
    } else {
        $s.TargetPath = $launcher
        $s.Arguments  = ""
    }
    $s.WorkingDirectory = $repo
    $ico = Join-Path $repo "assets/$($Ui.icon).ico"
    if (Test-Path -LiteralPath $ico) { $s.IconLocation = "$ico,0" }
    $s.Description = "$($script:AppName) — $($Ui.name)：$($Ui.comment)"
    $s.Save()
    Add-ToManifest $lnk
    $lnk
}

function New-NixShortcut($Ui, [string]$LocKey) {
    $dir = Get-LocationDir $LocKey
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $file = Join-Path $dir "shelfhand-$($Ui.key).desktop"
    $exec = Join-Path $repo $Ui.nix
    $icon = Join-Path $repo "assets/$($Ui.icon).png"
    $lines = @(
        "[Desktop Entry]"
        "Type=Application"
        "Version=1.0"
        "Name=shelfhand — $($Ui.name)"
        "Comment=$($Ui.comment)"
        "Exec=$exec"
        "Icon=$icon"
        "Terminal=$(if ($Ui.term) { 'true' } else { 'false' })"
        "Categories=AudioVideo;Utility;"
        "StartupNotify=false"
    )
    # .desktop 规范要求 UTF-8、LF
    [System.IO.File]::WriteAllText($file, (($lines -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))
    try { & chmod +x $file 2>$null } catch { }
    Add-ToManifest $file
    $file
}

function New-Shortcut($Ui, [string]$LocKey) {
    if ($script:PlatIsWin) { New-WinShortcut $Ui $LocKey } else { New-NixShortcut $Ui $LocKey }
}

# ============================ -Uninstall ============================
if ($Uninstall) {
    Title "删除快捷方式"
    $all = @(Get-Manifest)
    if (-not $all.Count) { Warn "清单里没有记录 —— 本程序没建过快捷方式，什么都不删。"; exit 0 }
    Dim "只删下面这些（本程序自己建的）："
    foreach ($p in $all) { Write-Host "    $p" }
    if (-not $Yes) {
        $a = Read-Host "  确认删除？(y/N)"
        if ($a -notmatch '^[yY]') { Warn "已取消"; exit 0 }
    }
    $n = 0
    foreach ($p in $all) {
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue; $n++ }
    }
    # 开始菜单子目录空了就一并收掉（只删自己那个子目录，不碰上层）
    if ($script:PlatIsWin) {
        $sub = Get-LocationDir "start"
        if ((Test-Path -LiteralPath $sub) -and -not @(Get-ChildItem -LiteralPath $sub -Force).Count) {
            Remove-Item -LiteralPath $sub -Force -ErrorAction SilentlyContinue
        }
    }
    Set-Content -LiteralPath (Get-ManifestPath) -Value "[]" -Encoding UTF8
    Ok "删了 $n 个。"
    exit 0
}

# ============================ 1. 环境报告 ============================
Title "$script:AppName — 安装辅助"
$plat = if ($script:PlatIsWin) { "Windows" } elseif ($script:PlatIsMac) { "macOS" } else { "Linux" }
Dim "仓库    : $repo"
Dim "平台    : $plat   PowerShell $($PSVersionTable.PSVersion)"
Dim "配置    : $(Get-ConfigPath)"
$pw = Find-Pwsh
Dim "pwsh 7  : $(if ($pw) { $pw } else { '没找到（只影响终端图形界面）' })"

Write-Host ""
Write-Host "  各界面可用性：" -ForegroundColor Cyan
$avail = @{}
foreach ($u in $UIS) {
    $t = Test-UiAvailable $u
    $avail[$u.key] = $t
    $launcher = if ($script:PlatIsWin) { $u.win } else { $u.nix }
    if ($t.ok) {
        Write-Host ("    $(PadDisp $u.name 22) 可用    双击 $launcher") -ForegroundColor Green
    } else {
        Write-Host ("    $(PadDisp $u.name 22) 不可用  $($t.why)") -ForegroundColor DarkGray
    }
}

# TUI 缺依赖时问一次要不要现在拉
if ($avail["tui"].ok -and -not (Test-Path -LiteralPath (Join-Path $repo "lib/Terminal.Gui.dll"))) {
    Write-Host ""
    Warn "终端图形界面还缺 Terminal.Gui 依赖（首次启动时也会自动拉）。"
    $doFetch = $false
    if (-not $Yes) {
        $a = Read-Host "  现在下载？(y/N)"
        $doFetch = ($a -match '^[yY]')
    }
    if ($doFetch) {
        & $pw -NoProfile -File (Join-Path $repo "assets/get-terminal-gui.ps1")
    } else { Dim "跳过，留给首次启动时自动处理。" }
}

# ============================ 2. 启动器检查 ============================
Write-Host ""
Write-Host "  根目录启动器：" -ForegroundColor Cyan
$wanted = if ($script:PlatIsWin) {
    @("start-gui.vbs", "start-web.vbs", "start-tui.cmd", "start-cli.cmd")
} else {
    @("start-web.sh", "start-tui.sh", "start-cli.sh")
}
$missing = @()
foreach ($f in $wanted) {
    $p = Join-Path $repo $f
    if (Test-Path -LiteralPath $p) {
        # Linux 上补执行位。启动器随仓库提交，但 git 不一定保住 +x
        if (-not $script:PlatIsWin) { try { & chmod +x $p 2>$null } catch { } }
        Write-Host ("    {0,-16} 在位" -f $f) -ForegroundColor Green
    } else {
        Write-Host ("    {0,-16} 缺失" -f $f) -ForegroundColor Red
        $missing += $f
    }
}
if ($missing.Count) {
    Warn "启动器是随仓库提交的，缺了说明检出不完整。恢复：git checkout -- $($missing -join ' ')"
}

<#
  -NoWsh：某些环境用组策略禁掉了 Windows Script Host，.vbs 起不来。
  退路是 conhost.exe --headless —— 它显式跳过 Windows Terminal 交接，
  于是不会出现那个关不掉的终端窗口。默认不生成这两个文件，免得根目录堆东西。
#>
if ($NoWsh -and $script:PlatIsWin) {
    Write-Host ""
    Write-Host "  生成不依赖 WSH 的启动器：" -ForegroundColor Cyan
    foreach ($pair in @(@("gui", "intake-gui.ps1", "-STA "), @("web", "intake-web.ps1", ""))) {
        $body = @(
            "@echo off"
            "rem 由 setup.ps1 -NoWsh 生成：WSH 被禁用时替代 start-$($pair[0]).vbs"
            "rem conhost --headless 显式跳过 Windows Terminal 交接，所以不会留下终端窗口。"
            "chcp 65001 >nul 2>nul"
            "setlocal"
            "start `"`" conhost.exe --headless powershell.exe -NoProfile $($pair[2])-ExecutionPolicy Bypass -File `"%~dp0src\$($pair[1])`" %*"
        ) -join "`r`n"
        $outp = Join-Path $repo "start-$($pair[0]).cmd"
        [System.IO.File]::WriteAllText($outp, $body + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
        Ok "start-$($pair[0]).cmd"
    }
    Dim "注意：这两个文件不在仓库里，是本机生成的。"
}

# ============================ 3. 配置提示 ============================
Write-Host ""
if (Test-IntakeConfigured) {
    Ok "已配置媒体库：$(Get-MediaRoot)"
    if (-not (Get-TmdbKey)) { Warn "但还没有 TMDB key —— 启动后在「设置」里填，或去 https://www.themoviedb.org/settings/api 申请" }
} else {
    Warn "还没配置媒体库根目录。"
    Dim "随便启动哪个界面，都会自动落在「设置」页引导你选目录、填 TMDB key。"
}

# ============================ 4. 快捷方式（默认不建） ============================
Title "快捷方式"

# 解析非交互参数
$picked = @()
if ($PSBoundParameters.ContainsKey('Shortcuts')) {
    if ($Shortcuts -and $Shortcuts.Trim().ToLower() -ne 'none') {
        foreach ($tok in @($Shortcuts -split ',')) {
            $t = $tok.Trim()
            if (-not $t) { continue }
            $bits = @($t -split ':')
            if ($bits.Count -ne 2) { Bad "看不懂「$t」，应该写成 界面:位置，如 web:start"; continue }
            $u = @($UIS | Where-Object { $_.key -eq $bits[0].ToLower() })[0]
            $l = @($LOCS | Where-Object { $_.key -eq $bits[1].ToLower() })[0]
            if (-not $u) { Bad "没有叫「$($bits[0])」的界面（可选 web/gui/tui/cli）"; continue }
            if (-not $l) { Bad "没有叫「$($bits[1])」的位置（可选 start/desktop）"; continue }
            if (-not $avail[$u.key].ok) { Bad "「$($u.name)」在本机不可用：$($avail[$u.key].why)"; continue }
            $picked += @{ ui = $u; loc = $l }
        }
    } else {
        Dim "-Shortcuts none：不建任何快捷方式。"
    }
} elseif ($Yes) {
    Dim "非交互模式，按默认走：不建任何快捷方式。"
} else {
    <#
      逐个勾选。编号固定：左列（位置一）是 1..N，右列（位置二）是 N+1..2N，
      不因为某个界面不可用就重排 —— 编号跟着界面走，看着稳定。
      默认全不选：直接回车就什么都不建。
    #>
    Write-Host "  要建快捷方式吗？" -ForegroundColor Cyan
    Write-Host "  直接回车 = 都不要（默认）。输编号勾选，逗号分隔，例如：1,4"
    Write-Host ""
    $n = $UIS.Count
    Write-Host ("       $(PadDisp "位置 = $($LOCS[0].name)" 30) 位置 = $($LOCS[1].name)") -ForegroundColor DarkGray
    for ($i = 0; $i -lt $n; $i++) {
        $u = $UIS[$i]
        if ($avail[$u.key].ok) {
            $left  = "[{0}] {1}" -f ($i + 1), $u.name
            $right = "[{0}] {1}" -f ($i + 1 + $n), $u.name
            Write-Host ("   $(PadDisp $left 30) $right")
        } else {
            Write-Host ("       $($u.name)（不可用：$($avail[$u.key].why)）") -ForegroundColor DarkGray
        }
    }
    Write-Host ""
    $ans = Read-Host "  勾选"
    if ($ans -and $ans.Trim()) {
        foreach ($tok in @($ans -split ',')) {
            $t = $tok.Trim()
            if (-not $t) { continue }
            if ($t -notmatch '^\d+$') { Bad "看不懂「$t」，只能输编号"; continue }
            $v = [int]$t
            if ($v -lt 1 -or $v -gt (2 * $n)) { Bad "编号 $v 超出范围（1-$(2 * $n)）"; continue }
            $li = [int][Math]::Floor(($v - 1) / $n)
            $ui = ($v - 1) % $n
            $u = $UIS[$ui]
            if (-not $avail[$u.key].ok) { Bad "编号 $v（$($u.name)）在本机不可用：$($avail[$u.key].why)"; continue }
            $picked += @{ ui = $u; loc = $LOCS[$li] }
        }
    }
}

Write-Host ""
if (-not $picked.Count) {
    Ok "没有创建任何快捷方式。"
    Dim "以后想建，随时再跑一次 setup.ps1。"
} else {
    foreach ($p in $picked) {
        try {
            $made = New-Shortcut $p.ui $p.loc.key
            Ok "$($p.loc.name) → $($p.ui.name)"
            Dim "   $made"
        } catch {
            Bad "建 $($p.loc.name) 的 $($p.ui.name) 失败：$($_.Exception.Message)"
        }
    }
    Write-Host ""
    Dim "要撤掉：pwsh ./setup.ps1 -Uninstall（只删这些，不动别的快捷方式）"
}

Write-Host ""
Line
Dim $script:TmdbNotice
Line
Write-Host ""
