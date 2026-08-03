<#
  shelfhand — setup.ps1 的快捷方式行为
  Copyright (C) 2026 Notes-Hub-Sharing — GPL-3.0，详见 LICENSE

  全平台可跑，不需要 TMDB key。

  用环境变量把「开始菜单 / 桌面 / 数据目录」全部重定向到沙箱，
  所以这个测试**不会**在跑测试的人机器上留下任何快捷方式。

  重点验证的是那条产品要求：**默认一个快捷方式都不建**，
  而且勾选是「界面 × 位置」逐个生效，不会连带创建没勾的。
#>
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
. (Join-Path $repo "src/intake-core.ps1")

$global:Fails = 0
function A([string]$d, $c, [string]$x) {
    if ($c) { Write-Output "  PASS  $d" } else { Write-Output "  FAIL  $d   $x"; $global:Fails++ }
}

$shell = if ($script:PlatIsWin) { "powershell" } else { Join-Path $PSHOME "pwsh" }
$setup = Join-Path $repo "setup.ps1"

$sand = Join-Path ([IO.Path]::GetTempPath()) ("pmi-setup-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
$startDir = Join-Path $sand "StartMenu"
$deskDir  = Join-Path $sand "Desktop"
$dataDir  = Join-Path $sand "Data"
foreach ($d in @($startDir, $deskDir, $dataDir)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }

# 记下真实开始菜单里现有的快捷方式，收尾时断言没被动过
$realStart = if ($script:PlatIsWin) { Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs" } else { Join-Path $HOME ".local/share/applications" }
$realBefore = @()
if (Test-Path -LiteralPath $realStart) {
    $realBefore = @(Get-ChildItem -LiteralPath $realStart -File -ErrorAction SilentlyContinue |
                    ForEach-Object { "$($_.Name)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" })
}

Write-Output "沙箱: $sand"
Write-Output ""

function Run-Setup([string[]]$ExtraArgs) {
    $a = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $setup) + $ExtraArgs
    # 三个重定向：快捷方式两个位置 + 数据目录（清单文件落在里面）
    $env:SHELFHAND_START_DIR   = $startDir
    $env:SHELFHAND_DESKTOP_DIR = $deskDir
    if ($script:PlatIsWin) { $env:LOCALAPPDATA = $dataDir } else { $env:XDG_CONFIG_HOME = $dataDir }
    & $shell @a 2>&1 | Out-String
}
function StartFiles { @(Get-ChildItem -LiteralPath $startDir -File -ErrorAction SilentlyContinue) }
function DeskFiles  { @(Get-ChildItem -LiteralPath $deskDir  -File -ErrorAction SilentlyContinue) }
# 每处都要 @()：函数返回单个元素时会被拆解成裸 FileInfo，
# 那时 (A) + (B) 会去找 FileInfo.op_Addition 然后炸掉
function BothFiles { @(StartFiles) + @(DeskFiles) }
function Clear-Both {
    foreach ($f in (BothFiles)) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
}

$realLocalAppData = $env:LOCALAPPDATA
$realXdg = $env:XDG_CONFIG_HOME

# ============================================================
Write-Output "===== 环境报告能正常跑完 ====="
$out = Run-Setup @("-Shortcuts", "none")
A "能跑完不报错" ($out -notmatch 'Exception|ParserError|CategoryInfo') "$($out.Substring(0, [Math]::Min(400, $out.Length)))"
A "报告了仓库路径" ($out -match '仓库') ""
A "报告了各界面可用性" ($out -match '各界面可用性') ""
A "含 TMDB 署名（合规）" ($out.Contains("is not endorsed, certified, or otherwise approved by TMDB")) ""
A "-Shortcuts none 时明确说不建" ($out -match '不建任何快捷方式|没有创建任何快捷方式') ""

Write-Output ""
Write-Output "===== 默认不建任何快捷方式（产品要求）====="
A "开始菜单目录为空" ((StartFiles).Count -eq 0) "有 $((StartFiles).Count) 个"
A "桌面目录为空"    ((DeskFiles).Count -eq 0)  "有 $((DeskFiles).Count) 个"

# 交互模式直接回车 = 都不要。用管道喂一个空行模拟。
$env:SHELFHAND_START_DIR = $startDir
$env:SHELFHAND_DESKTOP_DIR = $deskDir
if ($script:PlatIsWin) { $env:LOCALAPPDATA = $dataDir } else { $env:XDG_CONFIG_HOME = $dataDir }
$out2 = "" | & $shell -NoProfile -ExecutionPolicy Bypass -File $setup 2>&1 | Out-String
A "交互模式直接回车也什么都不建" (((StartFiles).Count -eq 0) -and ((DeskFiles).Count -eq 0)) "开始菜单 $((StartFiles).Count) 桌面 $((DeskFiles).Count)"
A "并且明确告知没建" ($out2 -match '没有创建任何快捷方式') ""

Write-Output ""
Write-Output "===== 只勾一个：web:start ====="
Clear-Both
$out3 = Run-Setup @("-Shortcuts", "web:start")
$sf = StartFiles
A "开始菜单里有且仅有 1 个" ($sf.Count -eq 1) "有 $($sf.Count) 个：$(($sf | ForEach-Object { $_.Name }) -join ', ')"
A "桌面仍为空（没连带创建）" ((DeskFiles).Count -eq 0) "桌面有 $((DeskFiles).Count) 个"
if ($sf.Count -eq 1) {
    # 命名规则两边不同，见下方「勾两个」那节的说明
    $wantName = if ($script:PlatIsWin) { "*网页界面*" } else { "*-web.desktop" }
    A "文件名点明是网页界面" ($sf[0].Name -like $wantName) "实际 $($sf[0].Name)"
    $ext = if ($script:PlatIsWin) { ".lnk" } else { ".desktop" }
    A "扩展名是 $ext" ($sf[0].Extension -eq $ext) "实际 $($sf[0].Extension)"
}

Write-Output ""
Write-Output "===== 勾两个：cli 的两个位置 ====="
Clear-Both
$out4 = Run-Setup @("-Shortcuts", "cli:start,cli:desktop")
A "开始菜单 1 个" ((StartFiles).Count -eq 1) "有 $((StartFiles).Count) 个"
A "桌面 1 个"    ((DeskFiles).Count -eq 1)  "有 $((DeskFiles).Count) 个"
<#
  文件命名两边不一样，断言要跟着分平台：
    Windows  .lnk      用中文显示名（"shelfhand 命令行界面.lnk"）
    Linux    .desktop  按惯例用 ASCII 标识（"shelfhand-cli.desktop"），
                       中文标题放在文件内容的 Name= 字段里
#>
$cliPat = if ($script:PlatIsWin) { "*命令行*" } else { "*-cli.desktop" }
$webPat = if ($script:PlatIsWin) { "*网页*" }   else { "*-web.desktop" }
$guiPat = if ($script:PlatIsWin) { "*图形*" }   else { "*-gui.desktop" }
A "两处都是命令行界面" (
    ((StartFiles).Count -eq 1) -and ((DeskFiles).Count -eq 1) -and
    (StartFiles)[0].Name -like $cliPat -and (DeskFiles)[0].Name -like $cliPat
) "开始菜单=$((StartFiles)[0].Name) 桌面=$((DeskFiles)[0].Name)"
A "没有连带创建网页/图形界面的" (
    @((BothFiles) | Where-Object { $_.Name -like $webPat -or $_.Name -like $guiPat }).Count -eq 0
) ""

# ---- 平台特有内容检查 ----
if ($script:PlatIsWin) {
    Write-Output ""
    Write-Output "===== Windows .lnk 内容 ====="
    Clear-Both
    [void](Run-Setup @("-Shortcuts", "gui:start,web:desktop"))
    $sh = New-Object -ComObject WScript.Shell
    $guiLnk = @(StartFiles)[0]
    $l = $sh.CreateShortcut($guiLnk.FullName)
    A "图形界面走 wscript.exe（不分配控制台）" ($l.TargetPath -like "*wscript.exe") "实际 $($l.TargetPath)"
    A "参数指向根目录的 start-gui.vbs" ($l.Arguments -like "*start-gui.vbs*") "实际 $($l.Arguments)"
    A "图标指向 icon-gui.ico" ($l.IconLocation -like "*icon-gui.ico*") "实际 $($l.IconLocation)"
    A "工作目录是仓库根" ($l.WorkingDirectory -eq $repo) "实际 $($l.WorkingDirectory)"
    $webLnk = @(DeskFiles)[0]
    $l2 = $sh.CreateShortcut($webLnk.FullName)
    A "网页界面图标是 icon-web.ico（各界面图标不同）" ($l2.IconLocation -like "*icon-web.ico*") "实际 $($l2.IconLocation)"
    A "指向的启动器都存在" ((Test-Path -LiteralPath (Join-Path $repo "start-gui.vbs")) -and (Test-Path -LiteralPath (Join-Path $repo "start-web.vbs"))) ""
} else {
    Write-Output ""
    Write-Output "===== Linux .desktop 内容 ====="
    Clear-Both
    [void](Run-Setup @("-Shortcuts", "cli:start"))
    $df = @(StartFiles)[0]
    $body = [System.IO.File]::ReadAllText($df.FullName)
    A "首行是 [Desktop Entry]" ($body.StartsWith("[Desktop Entry]")) ""
    A "Type=Application" ($body -match '(?m)^Type=Application$') ""
    A "Exec 指向根目录 start-cli.sh" ($body -match '(?m)^Exec=.*start-cli\.sh$') "$body"
    A "Icon 用 png 绝对路径" ($body -match '(?m)^Icon=/.*icon-cli\.png$') ""
    A "CLI 是终端程序 Terminal=true" ($body -match '(?m)^Terminal=true$') ""
    A "文件是 LF 行尾（.desktop 规范）" (-not $body.Contains("`r")) ""
    if (Get-Command desktop-file-validate -ErrorAction SilentlyContinue) {
        $v = (& desktop-file-validate $df.FullName 2>&1 | Out-String).Trim()
        A "desktop-file-validate 通过" (-not $v) "$v"
    } else {
        Write-Output "  跳过 desktop-file-validate（没装）"
    }
}

Write-Output ""
Write-Output "===== 参数校验 ====="
$outBad = Run-Setup @("-Shortcuts", "nope:start")
A "未知界面名被拒" ($outBad -match '没有叫') ""
$outBad2 = Run-Setup @("-Shortcuts", "web:nowhere")
A "未知位置名被拒" ($outBad2 -match '没有叫') ""
$outBad3 = Run-Setup @("-Shortcuts", "web")
A "缺冒号的写法被拒" ($outBad3 -match '看不懂') ""
if (-not $script:PlatIsWin) {
    $outBad4 = Run-Setup @("-Shortcuts", "gui:start")
    A "非 Windows 上拒绝建 WinForms 快捷方式" ($outBad4 -match '不可用') ""
}

Write-Output ""
Write-Output "===== -Uninstall 只删自己建的 ====="
Clear-Both
[void](Run-Setup @("-Shortcuts", "web:start,cli:desktop"))
# 混进一个不是本程序建的文件，必须活下来
$stranger = Join-Path $startDir "别人的快捷方式.txt"
Set-Content -LiteralPath $stranger -Value "not mine" -Encoding UTF8
$beforeCount = @(BothFiles).Count
A "卸载前共 $beforeCount 个（含 1 个外来文件）" ($beforeCount -eq 3) "实际 $beforeCount"
$outU = Run-Setup @("-Uninstall", "-Yes")
A "本程序建的都删了" (
    @((BothFiles) | Where-Object { $_.Name -like "*shelfhand*" }).Count -eq 0
) "还剩 $(@(BothFiles | ForEach-Object { $_.Name }) -join ', ')"
A "外来文件没被删" (Test-Path -LiteralPath $stranger) "被删了 —— 只能删自己建的"
$outU2 = Run-Setup @("-Uninstall", "-Yes")
A "重复卸载不报错" ($outU2 -notmatch 'Exception') ""

Write-Output ""
Write-Output "===== 不动使用者原有的快捷方式 ====="
$realAfter = @()
if (Test-Path -LiteralPath $realStart) {
    $realAfter = @(Get-ChildItem -LiteralPath $realStart -File -ErrorAction SilentlyContinue |
                   ForEach-Object { "$($_.Name)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" })
}
A "真实开始菜单里的文件一个没变" (
    (@(Compare-Object -ReferenceObject $realBefore -DifferenceObject $realAfter -ErrorAction SilentlyContinue).Count -eq 0)
) "变化：$((Compare-Object $realBefore $realAfter | ForEach-Object { "$($_.SideIndicator) $($_.InputObject)" }) -join '; ')"

# ---- 收尾 ----
if ($script:PlatIsWin) { $env:LOCALAPPDATA = $realLocalAppData } else { $env:XDG_CONFIG_HOME = $realXdg }
foreach ($k in @("SHELFHAND_START_DIR", "SHELFHAND_DESKTOP_DIR")) {
    Remove-Item -Path "Env:\$k" -ErrorAction SilentlyContinue
}
Remove-Item -LiteralPath $sand -Recurse -Force -ErrorAction SilentlyContinue

Write-Output ""
if ($global:Fails -eq 0) { Write-Output "全部通过" } else { Write-Output "!! $($global:Fails) 条失败" }
exit $(if ($global:Fails -eq 0) { 0 } else { 1 })
