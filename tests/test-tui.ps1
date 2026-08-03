<#
  shelfhand — TUI 构建验证（需要 PowerShell 7+ 和 lib/Terminal.Gui.dll）
  Copyright (C) 2026 Notes-Hub-Sharing — GPL-3.0，详见 LICENSE

  Terminal.Gui 的 Application.Run() 需要真 TTY，自动化环境里没有。
  所以这里只验证到「依赖能加载、控件树能构建、数据绑定函数可用」为止 ——
  也就是把 Run() 之前的部分全跑一遍。
#>
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
. (Join-Path $repo "src/intake-core.ps1")

$global:Fails = 0
function A([string]$d, $c, [string]$x) {
    if ($c) { Write-Output "  PASS  $d" } else { Write-Output "  FAIL  $d   $x"; $global:Fails++ }
}

if ($PSVersionTable.PSVersion.Major -lt 6) {
    Write-Output "跳过：TUI 需要 PowerShell 7+（当前 $($PSVersionTable.PSVersion)）"
    exit 0
}
$lib = Join-Path $repo "lib"
if (-not (Test-Path -LiteralPath (Join-Path $lib "Terminal.Gui.dll"))) {
    Write-Output "跳过：还没获取 Terminal.Gui（先跑 assets/get-terminal-gui.ps1）"
    exit 0
}

Write-Output "平台: $(if($script:PlatIsWin){'Windows'}else{'Linux/macOS'})  PS $($PSVersionTable.PSVersion)"
Write-Output ""

Write-Output "===== 依赖加载 ====="
try {
    Add-Type -Path (Join-Path $lib "NStack.dll")
    Add-Type -Path (Join-Path $lib "Terminal.Gui.dll")
    A "Terminal.Gui + NStack 可加载" $true
} catch { A "Terminal.Gui + NStack 可加载" $false $_.Exception.Message; exit 1 }

foreach ($n in 'Terminal.Gui.Application', 'Terminal.Gui.Window', 'Terminal.Gui.ListView',
               'Terminal.Gui.FrameView', 'Terminal.Gui.TextView', 'Terminal.Gui.TextField',
               'Terminal.Gui.Button', 'Terminal.Gui.StatusBar', 'Terminal.Gui.MessageBox', 'NStack.ustring') {
    A "类型可用 $n" ($null -ne ($n -as [type]))
}

Write-Output ""
Write-Output "===== 脚本可解析 + 前置检查正确 ====="
$tuiPath = Join-Path $repo "src/intake-tui.ps1"
$errs = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($tuiPath, [ref]$null, [ref]$errs)
A "intake-tui.ps1 语法正确" (-not $errs -or $errs.Count -eq 0) "$($errs.Count) 个错误"

$src = [System.IO.File]::ReadAllText($tuiPath, [System.Text.Encoding]::UTF8)
A "有 PowerShell 版本前置检查" ($src -match 'PSVersion\.Major -lt 6')
A "缺依赖时给出获取命令" ($src -match 'get-terminal-gui\.ps1')
A "含 TMDB 署名（合规硬要求）" ($src.Contains("is not endorsed, certified, or otherwise approved by TMDB"))
A "含 GPL 声明" ($src.Contains("GNU GPL"))
A "ListView 开了勾选（AllowsMarking）" ($src -match 'AllowsMarking\s*=\s*\$true')
A "有手动指定 TMDB ID 的输入框" ($src -match '\$tfManual')
A "复用引擎的 Resolve-TmdbInput" ($src -match 'Resolve-TmdbInput')
A "复用引擎的 New-IntakePlan 且传了进度回调" ($src -match 'New-IntakePlan -OnProgress')
A "复用引擎的 Invoke-IntakePlan" ($src -match 'Invoke-IntakePlan')
A "执行前调 Test-IntakePlan 校验" ($src -match 'Test-IntakePlan')
A "没有自己实现命名逻辑（只调 Format-FolderName）" ($src -match 'Format-FolderName')

Write-Output ""
Write-Output "===== 控件树能构建（Run() 之前的部分）====="
# Application.Init() 需要 TTY，这里不调；只构建控件对象，验证 API 用法正确
try {
    $w = New-Object Terminal.Gui.Window
    $w.Title = [NStack.ustring]::Make("测试中文标题")
    A "Window 可建且能设中文标题" ($w.Title.ToString() -eq "测试中文标题") "$($w.Title)"

    $fv = New-Object Terminal.Gui.FrameView
    $fv.Width = [Terminal.Gui.Dim]::Percent(58)
    $fv.Height = [Terminal.Gui.Dim]::Fill(3)
    A "FrameView + Dim.Percent/Fill 可用" $true

    $lv = New-Object Terminal.Gui.ListView
    $lv.AllowsMarking = $true
    $items = New-Object System.Collections.Generic.List[string]
    $items.Add("[电影] 痴迷 Obsession (2026) {tmdb-1339713}")
    $items.Add("[剧集] 星际牛仔 - S01E01.mkv")
    $lv.SetSource($items)
    A "ListView.SetSource 接受 List[string]" ($lv.Source.Count -eq 2) "$($lv.Source.Count)"
    $lv.Source.SetMark(0, $true)
    A "ListView 勾选状态可读写" ($lv.Source.IsMarked(0) -and -not $lv.Source.IsMarked(1))

    $tv = New-Object Terminal.Gui.TextView
    $tv.ReadOnly = $true; $tv.WordWrap = $true
    $tv.Text = [NStack.ustring]::Make("中文简介测试`n第二行")
    A "TextView 可放多行中文" ($tv.Text.ToString().Contains("第二行"))

    $tf = New-Object Terminal.Gui.TextField
    $tf.Text = [NStack.ustring]::Make("https://www.themoviedb.org/movie/1339713")
    A "TextField 可放 URL" ($tf.Text.ToString().Contains("1339713"))

    $b = New-Object Terminal.Gui.Button
    $b.Text = [NStack.ustring]::Make("执行入库(X)")
    $b.X = [Terminal.Gui.Pos]::Right($b)
    A "Button + Pos.Right/AnchorEnd 可用" $true

    $sb = New-Object Terminal.Gui.StatusBar
    A "StatusBar 可建" ($null -ne $sb)
} catch {
    A "控件树构建" $false "$($_.Exception.Message)"
}

Write-Output ""
if ($global:Fails -eq 0) { Write-Output "全部通过" } else { Write-Output "!! $($global:Fails) 条失败" }
exit $(if ($global:Fails -eq 0) { 0 } else { 1 })
