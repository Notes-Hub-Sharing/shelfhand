<#
  shelfhand — intake-tui.ps1（全屏终端界面，Terminal.Gui）

  Copyright (C) 2026 Notes-Hub-Sharing
  本程序是自由软件，依据 GNU GPL v3 或更新版本授权，不附带任何担保。详见 LICENSE。
  This program is free software under the GNU GPL v3 or later.
  It comes with ABSOLUTELY NO WARRANTY. See LICENSE.

  This program uses TMDB and the TMDB APIs but is not endorsed,
  certified, or otherwise approved by TMDB.

  ------------------------------------------------------------------
  依赖 Terminal.Gui（MIT）。先跑一次：
      pwsh ./assets/get-terminal-gui.ps1
  会把 DLL 下到 <仓库>/lib/（已 gitignore）。

  需要 PowerShell 7+：Terminal.Gui 走 .NET Core/8 目标，
  Windows PowerShell 5.1（.NET Framework）不在支持范围内。
  Windows 用户请用 intake-gui.ps1（WinForms）或 intake-web.ps1。

  适合 SSH 到 NAS 上用；支持鼠标（如果终端转发了鼠标事件）。
  ------------------------------------------------------------------
#>
[CmdletBinding()]
param()

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo = Split-Path -Parent $here
. (Join-Path $here "intake-core.ps1")

if ($PSVersionTable.PSVersion.Major -lt 6) {
    Write-Warning "TUI 需要 PowerShell 7+（当前 $($PSVersionTable.PSVersion)）。"
    Write-Warning "Windows 上请用 intake-gui.ps1（WinForms）或 intake-web.ps1（网页）。"
    exit 1
}

$lib = Join-Path $repo "lib"
$tgDll = Join-Path $lib "Terminal.Gui.dll"
if (-not (Test-Path -LiteralPath $tgDll)) {
    Write-Host "缺少 Terminal.Gui 依赖。先跑：" -ForegroundColor Yellow
    Write-Host "    pwsh $(Join-Path $repo 'assets/get-terminal-gui.ps1')" -ForegroundColor Yellow
    exit 1
}
try {
    Add-Type -Path (Join-Path $lib "NStack.dll")
    Add-Type -Path $tgDll
} catch {
    Write-Host "加载 Terminal.Gui 失败：$($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

$script:AppName    = "shelfhand"
$script:AppVersion = "0.1.0"
$script:AppRepo    = "https://github.com/Notes-Hub-Sharing/shelfhand"
$script:TmdbNotice = "This program uses TMDB and the TMDB APIs but is not endorsed, certified, or otherwise approved by TMDB."

$script:Plan  = @()
$script:Skips = @()

# Terminal.Gui 的很多 API 收 ustring，PowerShell 大多能隐式转，个别地方要显式包一下
function U([string]$s) { [NStack.ustring]::Make($s) }

[Terminal.Gui.Application]::Init()
$top = [Terminal.Gui.Application]::Top

# ---------------- 菜单 ----------------
$script:StatusText = "就绪"

function Show-Msg([string]$title, [string]$text) {
    [Terminal.Gui.MessageBox]::Query(72, 12, $title, $text, "确定") | Out-Null
}
function Ask-YesNo([string]$title, [string]$text) {
    ([Terminal.Gui.MessageBox]::Query(72, 12, $title, $text, "取消", "继续")) -eq 1
}

$win = New-Object Terminal.Gui.Window
$win.Title = U "$script:AppName $script:AppVersion"
$win.X = 0; $win.Y = 1
$win.Width  = [Terminal.Gui.Dim]::Fill()
$win.Height = [Terminal.Gui.Dim]::Fill(1)

# ---- 顶部信息 ----
$lblEnv = New-Object Terminal.Gui.Label
$lblEnv.X = 1; $lblEnv.Y = 0
$lblEnv.Width = [Terminal.Gui.Dim]::Fill(1)

function Update-Env {
    $cfg = Get-IntakeConfig
    $plat = if ($script:PlatIsWin) { "Windows" } elseif ($script:PlatIsMac) { "macOS" } else { "Linux" }
    $parts = @("$plat / PS $($PSVersionTable.PSVersion)")
    $parts += if ($cfg.MediaRoot) { "库 $($cfg.MediaRoot)" } else { "库未配置" }
    $parts += if (Get-TmdbKey) { "TMDB key 已配置" } else { "TMDB key 未配置" }
    $lblEnv.Text = U ($parts -join "   ")
}

# ---- 计划列表 ----
$frameList = New-Object Terminal.Gui.FrameView
$frameList.Title = U "计划（空格切换勾选，回车看详情）"
$frameList.X = 0; $frameList.Y = 1
$frameList.Width  = [Terminal.Gui.Dim]::Percent(58)
$frameList.Height = [Terminal.Gui.Dim]::Fill(3)

$lvPlan = New-Object Terminal.Gui.ListView
$lvPlan.X = 0; $lvPlan.Y = 0
$lvPlan.Width  = [Terminal.Gui.Dim]::Fill()
$lvPlan.Height = [Terminal.Gui.Dim]::Fill()
$lvPlan.AllowsMarking = $true      # 自带勾选框，正好对应「选中才入库」
$lvPlan.AllowsMultipleSelection = $true
$frameList.Add($lvPlan)

# ---- 右侧详情 ----
$frameDetail = New-Object Terminal.Gui.FrameView
$frameDetail.Title = U "详情 / 候选"
$frameDetail.X = [Terminal.Gui.Pos]::Right($frameList)
$frameDetail.Y = 1
$frameDetail.Width  = [Terminal.Gui.Dim]::Fill()
$frameDetail.Height = [Terminal.Gui.Dim]::Fill(3)

$tvDetail = New-Object Terminal.Gui.TextView
$tvDetail.X = 0; $tvDetail.Y = 0
$tvDetail.Width  = [Terminal.Gui.Dim]::Fill()
$tvDetail.Height = [Terminal.Gui.Dim]::Percent(45)
$tvDetail.ReadOnly = $true
$tvDetail.WordWrap = $true

$lblCandHint = New-Object Terminal.Gui.Label
$lblCandHint.X = 0; $lblCandHint.Y = [Terminal.Gui.Pos]::Bottom($tvDetail)
$lblCandHint.Width = [Terminal.Gui.Dim]::Fill()
$lblCandHint.Text = U "TMDB 候选（回车＝套用到这一部）"

$lvCand = New-Object Terminal.Gui.ListView
$lvCand.X = 0; $lvCand.Y = [Terminal.Gui.Pos]::Bottom($lblCandHint)
$lvCand.Width  = [Terminal.Gui.Dim]::Fill()
$lvCand.Height = [Terminal.Gui.Dim]::Fill(2)

$lblManual = New-Object Terminal.Gui.Label
$lblManual.X = 0; $lblManual.Y = [Terminal.Gui.Pos]::Bottom($lvCand)
$lblManual.Text = U "都不对，粘 TMDB 链接/ID："
$tfManual = New-Object Terminal.Gui.TextField
$tfManual.X = [Terminal.Gui.Pos]::Right($lblManual) + 1
$tfManual.Y = [Terminal.Gui.Pos]::Bottom($lvCand)
$tfManual.Width = [Terminal.Gui.Dim]::Fill(1)

$frameDetail.Add($tvDetail, $lblCandHint, $lvCand, $lblManual, $tfManual)

# ---- 底部按钮 ----
$btnScan = New-Object Terminal.Gui.Button
$btnScan.Text = U "扫描(S)"; $btnScan.X = 1; $btnScan.Y = [Terminal.Gui.Pos]::AnchorEnd(2)
$btnAll = New-Object Terminal.Gui.Button
$btnAll.Text = U "全选(A)"; $btnAll.X = [Terminal.Gui.Pos]::Right($btnScan) + 1; $btnAll.Y = $btnScan.Y
$btnGo = New-Object Terminal.Gui.Button
$btnGo.Text = U "执行入库(X)"; $btnGo.X = [Terminal.Gui.Pos]::Right($btnAll) + 1; $btnGo.Y = $btnScan.Y
$btnFix = New-Object Terminal.Gui.Button
$btnFix.Text = U "修匹配(F)"; $btnFix.X = [Terminal.Gui.Pos]::Right($btnGo) + 1; $btnFix.Y = $btnScan.Y
$btnQuit = New-Object Terminal.Gui.Button
$btnQuit.Text = U "退出(Q)"; $btnQuit.X = [Terminal.Gui.Pos]::Right($btnFix) + 1; $btnQuit.Y = $btnScan.Y

$win.Add($lblEnv, $frameList, $frameDetail, $btnScan, $btnAll, $btnGo, $btnFix, $btnQuit)

$statusBar = New-Object Terminal.Gui.StatusBar
function Set-Status([string]$t) {
    $script:StatusText = $t
    $statusBar.Items = @(
        (New-Object Terminal.Gui.StatusItem([Terminal.Gui.Key]::Null, (U $t), $null))
    )
    [Terminal.Gui.Application]::Refresh()
}

$top.Add($win, $statusBar)

# ============================ 数据绑定 ============================
function Get-PlanLabels {
    $root = Get-MediaRoot
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($r in $script:Plan) {
        $rel = $r.新路径
        if ($root -and $rel.StartsWith($root)) { $rel = $rel.Substring($root.Length).TrimStart('\', '/') }
        $flag = if ($r.置信度 -eq '高') { ' ' } else { '!' }
        $out.Add(("{0}[{1}] {2}" -f $flag, $r.类型, $rel))
    }
    $out
}

function Refresh-PlanList {
    $labels = Get-PlanLabels
    $lvPlan.SetSource($labels)
    # 高置信默认勾选，和 GUI/CLI 行为一致
    for ($i = 0; $i -lt $script:Plan.Count; $i++) {
        $lvPlan.Source.SetMark($i, [bool]$script:Plan[$i].选中)
    }
    $hi = @($script:Plan | Where-Object { $_.置信度 -eq '高' }).Count
    $frameList.Title = U "计划 $($script:Plan.Count) 条（高置信 $hi，! 需确认）"
    Show-RowDetail
}

function Get-CurrentRow {
    if (-not $script:Plan.Count) { return $null }
    $i = $lvPlan.SelectedItem
    if ($i -lt 0 -or $i -ge $script:Plan.Count) { return $null }
    $script:Plan[$i]
}

function Show-RowDetail {
    $row = Get-CurrentRow
    if (-not $row) {
        $tvDetail.Text = U "还没有计划。按「扫描」开始。"
        $lvCand.SetSource((New-Object System.Collections.Generic.List[string]))
        return
    }
    if (-not $row.候选) {
        $tvDetail.Text = U "【$($row.类型)】跟随主视频命名，不单独匹配。`n`n目标：$($row.新路径)"
        $lvCand.SetSource((New-Object System.Collections.Generic.List[string]))
        return
    }
    $c = $row.候选
    if (-not $c.overview) { $c.overview = Get-TmdbOverview $c.kind $c.id }
    $lines = @(
        "当前选定：$($c.zh)$(if ($c.orig -and $c.orig -ne $c.zh) { " / $($c.orig)" })  ($($c.year))  tmdb-$($c.id)"
        "置信度：$($row.置信度)   $($row.说明)"
        "链接：$($c.url)"
        ""
        "源文件：$(Split-Path $row.源 -Leaf)"
        "目标：$($row.新路径)"
        ""
        $c.overview
    )
    $tvDetail.Text = U ($lines -join "`n")

    # 判内容不判长度：@($null).Count 是 1，长度判断兜不住缺失的 all
    $all = @($c.all); if (-not $all -or -not $all[0]) { $all = @($c) }
    $labels = New-Object System.Collections.Generic.List[string]
    $cur = 0
    for ($k = 0; $k -lt $all.Count; $k++) {
        $x = $all[$k]
        $mark = if ($x.id -eq $c.id) { '*' } else { ' ' }
        $t = $x.zh
        if ($x.orig -and $x.orig -ne $x.zh) { $t = "$($x.zh) / $($x.orig)" }
        $labels.Add(("{0}{1}  ({2})  {3} 票  tmdb-{4}" -f $mark, $t, $x.year, $x.votes, $x.id))
        if ($x.id -eq $c.id) { $cur = $k }
    }
    $lvCand.SetSource($labels)
    if ($labels.Count) { $lvCand.SelectedItem = $cur }
}

function Apply-Candidate($Row, $Picked, [switch]$Manual) {
    # 改名/置信度/勾选全走引擎的 Set-PlanCandidate，四个界面行为一致
    $res = Set-PlanCandidate $script:Plan $Row $Picked -Manual:$Manual
    if ($res.Error) { Set-Status $res.Error; return }
    $keep = $lvPlan.SelectedItem
    Refresh-PlanList
    if ($keep -lt $script:Plan.Count) { $lvPlan.SelectedItem = $keep; Show-RowDetail }
    $why = if ($Manual) { "手动指定" } else { "人工确认" }
    Set-Status "已$why tmdb-$($Picked.id)，影响 $($res.Changed) 条"
}

# ============================ 事件 ============================
$lvPlan.add_SelectedItemChanged({ Show-RowDetail })

$lvCand.add_OpenSelectedItem({
    $row = Get-CurrentRow
    if (-not $row -or -not $row.候选) { return }
    $all = @($row.候选.all); if (-not $all -or -not $all[0]) { $all = @($row.候选) }
    $i = $lvCand.SelectedItem
    if ($i -lt 0 -or $i -ge $all.Count) { return }
    Apply-Candidate $row $all[$i]
})

$tfManual.add_KeyPress({
    param($sender, $e)
    if ($e.KeyEvent.Key -ne [Terminal.Gui.Key]::Enter) { return }
    $e.Handled = $true
    $row = Get-CurrentRow
    if (-not $row -or -not $row.候选) { Set-Status "这一行不需要指定候选"; return }
    $txt = $tfManual.Text.ToString().Trim()
    if (-not $txt) { return }
    Set-Status "正在查 TMDB …"
    # 链接/ID → 直接指定；其它文字 → 当关键词重搜，只换候选列表让用户自己挑。
    # 后者是「候选只有一项」的高置信行唯一的改选途径。
    $res = Resolve-CandidateInput $row $txt
    if ($res.mode -eq 'none') { Set-Status $res.error; return }
    $tfManual.Text = U ""
    if ($res.mode -eq 'id') {
        [void](Merge-RowCandidates $row @($res.cand))
        Apply-Candidate $row $res.cand -Manual
    } else {
        $merged = @(Merge-RowCandidates $row $res.cands)
        Show-RowDetail
        Set-Status "搜「$($res.query)」得到 $(@($res.cands).Count) 条，候选列表已刷新为 $($merged.Count) 项 —— 在候选里回车选一个"
    }
})

$doScan = {
    if (-not (Test-IntakeConfigured)) {
        Show-Msg "还没配置" "尚未配置媒体库根目录。`n`n请先用 CLI 或网页界面的「设置」指定：`n  pwsh ./src/intake-cli.ps1  然后选 6"
        return
    }
    Set-Status "正在扫描并查询 TMDB…"
    $res = New-IntakePlan -OnProgress {
        param($p)
        Set-Status ("[{0}] {1}/{2} {3}" -f $p.stage, $p.current, $p.total, $p.message)
    }
    $script:Plan  = @($res.Rows)
    $script:Skips = @($res.Skips)
    Refresh-PlanList
    $hi = @($script:Plan | Where-Object { $_.置信度 -eq '高' }).Count
    Set-Status "扫描完成：$($script:Plan.Count) 条，高置信 $hi，需确认 $($script:Plan.Count - $hi)"
    if ($script:Skips.Count) {
        Show-Msg "被跳过 $($script:Skips.Count) 项" ($script:Skips -join "`n")
    }
}
$btnScan.add_Clicked($doScan)

$btnAll.add_Clicked({
    if (-not $script:Plan.Count) { return }
    # 有未勾选的就全选，否则全不选
    $anyOff = $false
    for ($i = 0; $i -lt $script:Plan.Count; $i++) { if (-not $lvPlan.Source.IsMarked($i)) { $anyOff = $true; break } }
    for ($i = 0; $i -lt $script:Plan.Count; $i++) {
        $lvPlan.Source.SetMark($i, $anyOff)
        $script:Plan[$i].选中 = $anyOff
    }
    $lvPlan.SetNeedsDisplay()
    Set-Status $(if ($anyOff) { "已全选" } else { "已全不选" })
})

$btnGo.add_Clicked({
    if (-not $script:Plan.Count) { Set-Status "还没有计划"; return }
    # 以列表里的勾选状态为准
    for ($i = 0; $i -lt $script:Plan.Count; $i++) { $script:Plan[$i].选中 = [bool]$lvPlan.Source.IsMarked($i) }
    $sel = @($script:Plan | Where-Object { $_.选中 })
    if (-not $sel.Count) { Show-Msg "没有勾选" "没有勾选任何条目。用空格键勾选，或按「全选」。"; return }
    $err = Test-IntakePlan $sel
    if ($err) { Show-Msg "校验失败，未做任何改动" (($err | Select-Object -First 15) -join "`n"); return }
    if (-not (Ask-YesNo "确认执行" "将移动 $($sel.Count) 个文件并归位。`n执行后会生成撤销脚本。")) { return }
    Set-Status "正在入库…"
    $res = Invoke-IntakePlan $sel -OnProgress {
        param($p); Set-Status ("移动 {0}/{1}" -f $p.current, $p.total)
    }
    $msg = @("入库 $($res.Moved) 个文件。")
    if ($res.Undo)   { $msg += "撤销脚本：$($res.Undo)" }
    if ($res.Errors) { $msg += ""; $msg += "失败："; $msg += @($res.Errors | Select-Object -First 10) }
    $msg += ""; $msg += (Start-PlexScan)
    $msg += ""; $msg += "建议接着按「修匹配」。"
    Show-Msg "完成" ($msg -join "`n")
    $script:Plan = @()
    Refresh-PlanList
    Set-Status "入库完成"
})

$btnFix.add_Clicked({
    if (-not (Get-PlexToken)) {
        Show-Msg "读不到 Plex token" "Windows 走注册表，Linux 读 Preferences.xml。`n可在配置里用 PlexPrefsPath 指定路径。"
        return
    }
    Set-Status "正在查询 Plex 未匹配条目…"
    $items = @(Get-PlexUnmatched)
    if (-not $items.Count) { Show-Msg "修匹配" "很好，没有未匹配的条目。"; Set-Status "就绪"; return }
    $i = 0
    foreach ($it in $items) { $i++; Set-Status "拉取候选 $i/$($items.Count)"; [void](Resolve-PlexMatch $it) }
    $lines = @($items | ForEach-Object { "[$($_.库)] $($_.标题) ($($_.年份))`n    -> $($_.建议)  候选数 $($_.候选数)" })
    if (-not (Ask-YesNo "强制匹配 $($items.Count) 条？" ($lines -join "`n"))) { Set-Status "已取消"; return }
    $ok = 0; $ng = 0
    foreach ($it in $items) { if (Set-PlexMatch $it) { $ok++ } else { $ng++ } }
    Show-Msg "修匹配完成" "成功 $ok 条，失败 $ng 条。"
    Set-Status "修匹配完成：成功 $ok / 失败 $ng"
})

$btnQuit.add_Clicked({ [Terminal.Gui.Application]::RequestStop() })

# 快捷键
$top.add_KeyPress({
    param($sender, $e)
    switch ($e.KeyEvent.Key) {
        ([Terminal.Gui.Key]::S) { & $doScan; $e.Handled = $true }
        ([Terminal.Gui.Key]::Q) { [Terminal.Gui.Application]::RequestStop(); $e.Handled = $true }
    }
})

# ============================ 启动 ============================
Sync-EngineState | Out-Null
if (Test-IntakeConfigured) { Initialize-IntakeDirs }
Update-Env
Refresh-PlanList
Set-Status "$script:TmdbNotice"

try {
    [Terminal.Gui.Application]::Run()
} finally {
    [Terminal.Gui.Application]::Shutdown()
}
Write-Host ""
Write-Host $script:TmdbNotice -ForegroundColor DarkGray
