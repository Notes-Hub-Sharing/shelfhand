<#
  shelfhand — intake-gui.ps1（WinForms 图形界面，仅 Windows）

  Copyright (C) 2026 Notes-Hub-Sharing
  本程序是自由软件，依据 GNU GPL v3 或更新版本授权，不附带任何担保。详见 LICENSE。
  This program is free software under the GNU GPL v3 or later.
  It comes with ABSOLUTELY NO WARRANTY. See LICENSE.

  This program uses TMDB and the TMDB APIs but is not endorsed,
  certified, or otherwise approved by TMDB.

  这只是薄壳，业务逻辑全在 intake-core.ps1 里。
  Linux/macOS 请用 intake-web.ps1（网页 UI）/ intake-tui.ps1 / intake-cli.ps1。
#>
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

<#
  启动阶段出错必须让用户看见。

  根目录的 start-gui.vbs 是无控制台启动的（那是它存在的意义），
  所以 Write-Error / 未捕获异常的红字谁也看不到 —— 用户的体验是
  「双击图标，什么都没发生」。这个 trap 把启动期的终止性错误落盘并弹窗。
  （界面跑起来之后，事件处理器里的错误由 WinForms 自己管，不走这里。）
#>
trap {
    $err = "$($_.Exception.Message)`r`n`r`n位置：$($_.InvocationInfo.PositionMessage)"
    try {
        # 可能在 dot-source 引擎之前就炸了，那时 Get-DataDir 还不存在
        $dir = if (Get-Command Get-DataDir -ErrorAction SilentlyContinue) { Get-DataDir }
               else { Join-Path $env:LOCALAPPDATA "shelfhand" }
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        "[$([DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss'))] $err" |
            Out-File -LiteralPath (Join-Path $dir "gui-startup-error.log") -Append -Encoding UTF8
        $err += "`r`n`r`n（已记入 $(Join-Path $dir 'gui-startup-error.log')）"
    } catch { }
    try { [void][System.Windows.Forms.MessageBox]::Show($err, "shelfhand — 启动失败", 'OK', 'Error') } catch { }
    exit 1
}

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here "intake-core.ps1")

if (-not $script:PlatIsWin) {
    Write-Warning "这个界面依赖 WinForms，只能在 Windows 上跑。"
    Write-Warning "Linux/macOS 请改用 intake-web.ps1（网页）/ intake-tui.ps1 / intake-cli.ps1"
    exit 1
}

$script:Plan  = @()
$script:Skips = @()
$script:Fix   = @()
$script:ManualPick = $false   # 区分「粘贴 ID 手动指定」和「在候选列表里人工确认」

# ---------------- 主窗口 ----------------
$form = New-Object Windows.Forms.Form
$form.Text = "$script:AppName  $script:AppVersion"
$form.Size = New-Object Drawing.Size(1280, 780)
$form.StartPosition = "CenterScreen"
$form.MinimumSize = New-Object Drawing.Size(1080, 640)
$form.Font = New-Object Drawing.Font("Microsoft YaHei UI", 9)
# 高 DPI 缩放下让 .NET 自己换算尺寸，否则绝对坐标会错位
$form.AutoScaleDimensions = New-Object Drawing.SizeF(96, 96)
$form.AutoScaleMode = [Windows.Forms.AutoScaleMode]::Dpi
# 不设的话标题栏、任务栏、Alt-Tab 里显示的都是 PowerShell 的蓝图标
$iconFile = Join-Path (Split-Path -Parent $here) "assets/icon-gui.ico"
if (Test-Path -LiteralPath $iconFile) {
    try { $form.Icon = New-Object Drawing.Icon($iconFile) } catch { }
}

$tabs = New-Object Windows.Forms.TabControl
$tabs.Dock = "Fill"
$form.Controls.Add($tabs)

$status = New-Object Windows.Forms.StatusStrip
$statusLabel = New-Object Windows.Forms.ToolStripStatusLabel
$statusLabel.Text = "就绪"
[void]$status.Items.Add($statusLabel)
$form.Controls.Add($status)
function Say($t) { $statusLabel.Text = $t; $form.Refresh() }

# ================= 页签 1：入库 =================
$tab1 = New-Object Windows.Forms.TabPage; $tab1.Text = "入库"; $tab1.Padding = New-Object Windows.Forms.Padding(8)
[void]$tabs.TabPages.Add($tab1)

# 用 FlowLayoutPanel 而非绝对坐标，高 DPI 下按钮不会重叠
function New-Bar($height) {
    $p = New-Object Windows.Forms.FlowLayoutPanel
    $p.Dock = "Top"; $p.Height = $height; $p.FlowDirection = "LeftToRight"; $p.WrapContents = $false
    $p.Padding = New-Object Windows.Forms.Padding(0, 4, 0, 4)
    $p
}
function New-Btn($text, $w, $h) {
    $b = New-Object Windows.Forms.Button
    $b.Text = $text; $b.AutoSize = $false
    $b.Size = New-Object Drawing.Size($w, $h)
    $b.Margin = New-Object Windows.Forms.Padding(0, 0, 8, 0)
    $b
}

$top = New-Bar 40
$btnScan = New-Btn "扫描 _入库" 110 28
$btnOpen = New-Btn "打开投放目录" 110 28
$lblKey = New-Object Windows.Forms.Label
$lblKey.AutoSize = $true; $lblKey.Margin = New-Object Windows.Forms.Padding(8, 7, 0, 0)
$top.Controls.AddRange([Windows.Forms.Control[]]@($btnScan, $btnOpen, $lblKey))

$bottom = New-Object Windows.Forms.FlowLayoutPanel
$bottom.Dock = "Bottom"; $bottom.Height = 46; $bottom.FlowDirection = "LeftToRight"; $bottom.WrapContents = $false
$bottom.Padding = New-Object Windows.Forms.Padding(0, 7, 0, 0)
$btnAll  = New-Btn "全选"   70 28
$btnNone = New-Btn "全不选" 70 28
$btnGo   = New-Btn "执行入库" 120 30
$btnGo.BackColor = [Drawing.Color]::FromArgb(0, 120, 212); $btnGo.ForeColor = [Drawing.Color]::White; $btnGo.FlatStyle = "Flat"
$btnGo.Margin = New-Object Windows.Forms.Padding(16, 0, 8, 0)
$lblCount = New-Object Windows.Forms.Label
$lblCount.AutoSize = $true; $lblCount.Margin = New-Object Windows.Forms.Padding(8, 7, 0, 0)
$bottom.Controls.AddRange([Windows.Forms.Control[]]@($btnAll, $btnNone, $btnGo, $lblCount))

$split = New-Object Windows.Forms.SplitContainer
$split.Dock = "Fill"
# Panel2MinSize / SplitterDistance 都要等控件有真实宽度后再设（见文件末尾的 Shown 事件），
# 否则 SplitContainer 默认宽只有 150，会抛 "SplitterDistance must be between ..."

# WinForms 是「后添加的先停靠」：Fill 必须最先添加，否则会抢占整个客户区、把 Top/Bottom 压在下面
$tab1.Controls.Add($split)
$tab1.Controls.Add($top)
$tab1.Controls.Add($bottom)

$grid = New-Object Windows.Forms.DataGridView
$grid.Dock = "Fill"; $grid.AllowUserToAddRows = $false; $grid.AllowUserToDeleteRows = $false
$grid.SelectionMode = "FullRowSelect"; $grid.MultiSelect = $false
$grid.RowHeadersVisible = $false; $grid.AutoSizeColumnsMode = "None"
$grid.EditMode = "EditOnEnter"
$split.Panel1.Controls.Add($grid)

# 注意：必须逐列 Add。$grid.Columns.AddRange(@(...)) 会失败 ——
# PowerShell 的 @() 生成 Object[]，无法隐式转换成 AddRange 需要的 DataGridViewColumn[]
function Add-Col($g, $col, $header, $width, $ro) {
    $col.HeaderText = $header
    $col.Width = $width
    if ($ro) { $col.ReadOnly = $true }
    [void]$g.Columns.Add($col)
}
Add-Col $grid (New-Object Windows.Forms.DataGridViewCheckBoxColumn) "☑"                34  $false
Add-Col $grid (New-Object Windows.Forms.DataGridViewTextBoxColumn)  "类型"             52  $true
Add-Col $grid (New-Object Windows.Forms.DataGridViewTextBoxColumn)  "源文件"           300 $true
Add-Col $grid (New-Object Windows.Forms.DataGridViewTextBoxColumn)  "新路径（可编辑）" 340 $false
Add-Col $grid (New-Object Windows.Forms.DataGridViewTextBoxColumn)  "置信"             44  $true
Add-Col $grid (New-Object Windows.Forms.DataGridViewTextBoxColumn)  "说明"             260 $true

# 右侧详情：全用 Dock，不用绝对坐标（高 DPI 安全）
$side = New-Object Windows.Forms.Panel; $side.Dock = "Fill"; $side.Padding = New-Object Windows.Forms.Padding(8)

$pic = New-Object Windows.Forms.PictureBox
$pic.Dock = "Top"; $pic.Height = 300
$pic.SizeMode = "Zoom"; $pic.BorderStyle = "FixedSingle"

$info = New-Object Windows.Forms.TextBox
$info.Multiline = $true; $info.ReadOnly = $true; $info.ScrollBars = "Vertical"
$info.Dock = "Top"; $info.Height = 92
$info.BackColor = [Drawing.Color]::White

# 候选区：用列表而不是下拉框，这样所有候选一眼看全、当前选定的一目了然
$candBar = New-Object Windows.Forms.Panel; $candBar.Dock = "Fill"
$lblCand = New-Object Windows.Forms.Label
$lblCand.Dock = "Top"; $lblCand.Height = 44
$lblCand.Text = "TMDB 候选 —— 点开下拉菜单切换，海报和简介会跟着变；只有一项时用下面的关键词重搜"
$lblCand.ForeColor = [Drawing.Color]::DimGray

<#
  三个按钮用 TableLayoutPanel 等分列，不用 FlowLayoutPanel。
  原来是 Flow + 固定像素宽（200+130+140，加边距约需 494px），
  而 Panel2MinSize 只有 300 —— 窗口一窄「套用这个候选」就被切掉，
  偏偏那是最关键的按钮。等分列会按比例一起缩，谁都不会被裁。
#>
$btnRow = New-Object Windows.Forms.TableLayoutPanel
$btnRow.Dock = "Bottom"; $btnRow.Height = 38
$btnRow.ColumnCount = 3; $btnRow.RowCount = 1
foreach ($pct in @(34, 33, 33)) {
    [void]$btnRow.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Percent, $pct)))
}
[void]$btnRow.RowStyles.Add((New-Object Windows.Forms.RowStyle([Windows.Forms.SizeType]::Percent, 100)))

function New-FlatBtn($text, $color) {
    $b = New-Object Windows.Forms.Button
    $b.Text = $text; $b.Dock = "Fill"; $b.FlatStyle = "Flat"
    $b.Margin = New-Object Windows.Forms.Padding(2, 2, 2, 2)
    $b.AutoEllipsis = $true          # 极窄时用省略号收尾，而不是硬裁
    if ($color) { $b.BackColor = $color }
    $b
}
$btnOpenTmdb  = New-FlatBtn "🔗 TMDB 页面"  ([Drawing.Color]::FromArgb(230, 240, 255))
$btnOpenSrc   = New-FlatBtn "源文件位置"     $null
$btnApplyCand = New-FlatBtn "✓ 套用这个候选" ([Drawing.Color]::FromArgb(215, 245, 215))
$btnRow.Controls.Add($btnOpenTmdb,  0, 0)
$btnRow.Controls.Add($btnOpenSrc,   1, 0)
$btnRow.Controls.Add($btnApplyCand, 2, 0)

# 高亮候选的剧情简介 —— 光有标题年份没法确定是哪一部。Fill 吃掉下拉框省下的空间
$candInfo = New-Object Windows.Forms.TextBox
$candInfo.Multiline = $true; $candInfo.ReadOnly = $true; $candInfo.ScrollBars = "Vertical"
$candInfo.Dock = "Fill"; $candInfo.BackColor = [Drawing.Color]::FromArgb(252, 252, 245)

<#
  候选用下拉菜单而不是 ListBox。
  ListBox 挤在这一小块里只能露 5、6 行，得逐行滚才能看完 12 个候选；
  下拉框关闭时一行显示当前选定，展开时一次铺开全部，省下的竖向空间给海报和简介。
  DropDownWidth 设得比控件本身宽，长标题展开时才看得全。
#>
$cmbCand = New-Object Windows.Forms.ComboBox
$cmbCand.Dock = "Top"
$cmbCand.DropDownStyle = [Windows.Forms.ComboBoxStyle]::DropDownList
$cmbCand.MaxDropDownItems = 15
$cmbCand.DropDownWidth = 620
$cmbCand.Font = New-Object Drawing.Font("Microsoft YaHei UI", 9.5)

# 手动指定：粘 TMDB 链接/ID 一锤定音，或输关键词重新搜一遍候选。
# 后者是让「候选列表只有一项」的高置信行（唯一候选 / 名字里写了 ID）也能改。
$manualRow = New-Object Windows.Forms.Panel
$manualRow.Dock = "Bottom"; $manualRow.Height = 32
$btnUseManual = New-Object Windows.Forms.Button
$btnUseManual.Text = "查"; $btnUseManual.Dock = "Right"; $btnUseManual.Width = 70
$btnUseManual.FlatStyle = "Flat"
$txtManual = New-Object Windows.Forms.TextBox
$txtManual.Dock = "Fill"
# 不用 TextBox.PlaceholderText —— 那是 .NET Core/5+ 才有的属性，
# Windows PowerShell 5.1 跑在 .NET Framework 上会报「找不到属性」。提示放标签里。
$lblManual = New-Object Windows.Forms.Label
$lblManual.Text = "都不对？粘链接/ID 或输关键词："; $lblManual.Dock = "Left"; $lblManual.Width = 205
$lblManual.TextAlign = "MiddleLeft"; $lblManual.ForeColor = [Drawing.Color]::DimGray
$manualRow.Controls.Add($txtManual)      # Fill 先加
$manualRow.Controls.Add($btnUseManual)
$manualRow.Controls.Add($lblManual)

# Fill 的先加，然后 Top（lblCand → cmbCand 的显示顺序靠倒序添加），最后 Bottom
$candBar.Controls.Add($candInfo)         # Fill
$candBar.Controls.Add($cmbCand)          # Top（后加的排更上面，所以这个在 lblCand 下方）
$candBar.Controls.Add($lblCand)          # Top
$candBar.Controls.Add($manualRow)        # Bottom
$candBar.Controls.Add($btnRow)           # Bottom

$side.Controls.Add($candBar)   # Fill 先加
$side.Controls.Add($info)
$side.Controls.Add($pic)
$split.Panel2.Controls.Add($side)

function Update-Count {
    $n = 0
    for ($i = 0; $i -lt $grid.Rows.Count; $i++) { if ($grid.Rows[$i].Cells[0].Value) { $n++ } }
    $lblCount.Text = "已勾选 $n / 共 $($grid.Rows.Count) 条"
}

function Load-Poster($url) {
    $pic.Image = $null
    if (-not $url) { return }
    try {
        $wc = New-Object Net.WebClient
        $bytes = $wc.DownloadData($url)
        $ms = New-Object IO.MemoryStream($bytes, 0, $bytes.Length)
        $pic.Image = [Drawing.Image]::FromStream($ms)
    } catch { }
}

<#
  填右侧详情。必须是独立函数并在多处显式调用 ——
  只挂 SelectionChanged 是不行的：Fill-Grid 里 Rows.Add() 会立刻触发一次
  SelectionChanged，那时 Tag 还没赋值，处理函数直接 return；之后点同一行
  选中项没变化、事件不再触发，右侧就永远是空的。
#>
function Show-Detail {
    if ($grid.CurrentRow -eq $null) { return }
    $row = $grid.CurrentRow.Tag
    $cmbCand.Items.Clear()
    if ($row -eq $null) { $info.Text = ""; $pic.Image = $null; return }

    if ($row.类型 -eq '字幕') {
        $info.Text = "【字幕】跟随主视频命名，不单独匹配。`r`n`r`n源: $($row.源)`r`n`r`n目标: $($row.新路径)"
        $pic.Image = $null
        $lblCand.Text = "字幕文件无需选择候选 —— 改主视频那一行即可，字幕会跟着走"
        return
    }
    $lblCand.Text = "TMDB 候选 —— 点开下拉菜单切换，海报和简介会跟着变；只有一项时用下面的关键词重搜"

    $cand = $row.候选
    if ($cand -eq $null) { $info.Text = "源: $($row.源)`r`n`r`n目标: $($row.新路径)"; $pic.Image = $null; return }

    $info.Text = @(
        "当前选定: $($cand.zh)" + $(if ($cand.orig -and $cand.orig -ne $cand.zh) { " / $($cand.orig)" } else { "" }) + "  ($($cand.year))  tmdb-$($cand.id)"
        "置信度  : $($row.置信度)   $($row.说明)"
        ""
        "源文件  : $(Split-Path $row.源 -Leaf)"
        "目标    : $($row.新路径.Substring($script:Root.Length + 1))"
    ) -join "`r`n"

    # 判内容不判长度：@($null).Count 是 1，所以 -eq 0 这种兜底永远不触发，
    # 结果是下拉框里出现一个空白项、按「套用」把 $null 送进改名逻辑。
    $all = @($cand.all)
    if (-not $all -or -not $all[0]) { $all = @($cand) }
    $curIdx = 0
    for ($k = 0; $k -lt $all.Count; $k++) {
        $one = $all[$k]
        $mark = ""
        $t = $one.zh
        if ($one.orig -and $one.orig -ne $one.zh) { $t = "$($one.zh) / $($one.orig)" }
        [void]$cmbCand.Items.Add("$mark$t  ($($one.year))   tmdb-$($one.id)")
        if ($one.id -eq $cand.id) { $curIdx = $k }
    }
    $cmbCand.SelectedIndex = $curIdx
    Show-CandDetail
}

# 高亮候选的详情（海报 + 简介 + 链接），随 ListBox 高亮变化
function Get-HighlightedCand {
    if ($grid.CurrentRow -eq $null -or $grid.CurrentRow.Tag -eq $null) { return $null }
    $cand = $grid.CurrentRow.Tag.候选
    if ($cand -eq $null) { return $null }
    $all = @($cand.all)
    if (-not $all -or -not $all[0]) { $all = @($cand) }
    if ($cmbCand.SelectedIndex -lt 0 -or $cmbCand.SelectedIndex -ge $all.Count) { return $cand }
    $all[$cmbCand.SelectedIndex]
}

function Show-CandDetail {
    $one = Get-HighlightedCand
    if ($one -eq $null) { $candInfo.Text = ""; $pic.Image = $null; return }
    $title = $one.zh
    if ($one.orig -and $one.orig -ne $one.zh) { $title = "$($one.zh)  /  $($one.orig)" }
    $kindTxt = if ($one.kind -eq 'tv') { '剧集' } else { '电影' }
    $candInfo.Text = @(
        "$title  ($($one.year))   $kindTxt   tmdb-$($one.id)"
        "$($one.url)"
        ""
        "正在取简介…"
    ) -join "`r`n"
    Load-Poster $one.poster
    # 简介按需拉取（搜索结果里 zh-CN 常常是空的），拉到后写回候选对象做缓存
    if (-not $one.overview) {
        $one.overview = Get-TmdbOverview $one.kind $one.id
    }
    $candInfo.Text = @(
        "$title  ($($one.year))   $kindTxt   tmdb-$($one.id)"
        "$($one.url)"
        ""
        $one.overview
    ) -join "`r`n"
}

function Fill-Grid {
    $grid.Rows.Clear()
    foreach ($r in $script:Plan) {
        $i = $grid.Rows.Add($r.选中, $r.类型, (Split-Path $r.源 -Leaf), $r.新路径.Substring($script:Root.Length + 1), $r.置信度, $r.说明)
        $grid.Rows[$i].Tag = $r
        if ($r.置信度 -ne "高") { $grid.Rows[$i].DefaultCellStyle.BackColor = [Drawing.Color]::FromArgb(255, 249, 219) }
    }
    Update-Count
    if ($grid.Rows.Count -gt 0) {
        $grid.CurrentCell = $grid.Rows[0].Cells[2]
        $grid.Rows[0].Selected = $true
    }
    Show-Detail          # Tag 赋值完之后必须手动刷一次
}

$btnScan.Add_Click({
    $k = Get-TmdbKey
    if (-not $k) {
        $lblKey.Text = "⚠ 未配置 TMDB key（只能处理名字里已写 {tmdb-123} 的）"
        $lblKey.ForeColor = [Drawing.Color]::Firebrick
    } else {
        $lblKey.Text = "✓ TMDB key 已加载"
        $lblKey.ForeColor = [Drawing.Color]::SeaGreen
    }
    Say "正在扫描并查询 TMDB…"
    $btnScan.Enabled = $false
    try {
        $res = New-IntakePlan -OnProgress { param($p) Say "$($p.message)  ($($p.current)/$($p.total))" }
        $script:Plan  = $res.Rows
        $script:Skips = $res.Skips
        Fill-Grid
        $m = "扫描完成：$($script:Plan.Count) 条待入库"
        if ($script:Skips.Count) { $m += "，$($script:Skips.Count) 项被跳过" }
        Say $m
        if ($script:Skips.Count) {
            [Windows.Forms.MessageBox]::Show(($script:Skips -join "`r`n"), "被跳过的项（$($script:Skips.Count)）", "OK", "Information") | Out-Null
        }
    } catch {
        [Windows.Forms.MessageBox]::Show($_.Exception.Message, "扫描出错", "OK", "Error") | Out-Null
        Say "扫描出错"
    } finally { $btnScan.Enabled = $true }
})

$btnOpen.Add_Click({ Sync-EngineState | Out-Null; [void](Show-InFileManager $script:Inbox) })
$btnAll.Add_Click({  for ($i=0; $i -lt $grid.Rows.Count; $i++) { $grid.Rows[$i].Cells[0].Value = $true  }; Update-Count })
$btnNone.Add_Click({ for ($i=0; $i -lt $grid.Rows.Count; $i++) { $grid.Rows[$i].Cells[0].Value = $false }; Update-Count })
$grid.Add_CurrentCellDirtyStateChanged({ if ($grid.IsCurrentCellDirty) { $grid.CommitEdit("Commit") } })
$grid.Add_CellValueChanged({ Update-Count })

# 多个入口都刷一次，避免漏触发
$grid.Add_SelectionChanged({ Show-Detail })
$grid.Add_RowEnter({ Show-Detail })
$grid.Add_CellClick({ Show-Detail })
# 换高亮项时，海报和简介跟着换，方便对比
$cmbCand.Add_SelectedIndexChanged({ Show-CandDetail })
# 下拉框点击就是展开，DoubleClick 没意义；用回车套用
$cmbCand.Add_KeyDown({ if ($_.KeyCode -eq [Windows.Forms.Keys]::Enter -and -not $cmbCand.DroppedDown) { $btnApplyCand.PerformClick() } })

$btnOpenTmdb.Add_Click({
    $one = Get-HighlightedCand
    if ($one -eq $null -or -not $one.url) { Say "先在右边候选列表里选一项"; return }
    if (Open-Url $one.url) { Say "已在浏览器打开 tmdb-$($one.id)" } else { Say "打开浏览器失败，链接：$($one.url)" }
})

$useManualHandler = {
    if ($grid.CurrentRow -eq $null -or $grid.CurrentRow.Tag -eq $null) { Say "先在左边选一行"; return }
    $curRow = $grid.CurrentRow.Tag
    if (-not $curRow.候选) { Say "这一行不需要指定（字幕跟随主视频）"; return }

    Say "正在查 TMDB …"
    $res = Resolve-CandidateInput $curRow $txtManual.Text
    if ($res.mode -eq 'none') { Say $res.error; return }

    if ($res.mode -eq 'id') {
        # 精确指定：插到候选最前面选中，再走套用逻辑（一起改这一整部的所有文件）
        [void](Merge-RowCandidates $curRow @($res.cand))
        Show-Detail
        $cmbCand.SelectedIndex = 0
        $script:ManualPick = $true
        try { $btnApplyCand.PerformClick() } finally { $script:ManualPick = $false }
        $txtManual.Clear()
    } else {
        # 关键词重搜：只换候选列表，不自动套用 —— 让用户自己在下拉里挑，
        # 挑完按「套用这个候选」。搜索结果不该未经确认就改路径。
        $merged = @(Merge-RowCandidates $curRow $res.cands)
        Show-Detail
        $cmbCand.SelectedIndex = 0
        Show-CandDetail
        $txtManual.Clear()
        Say "搜「$($res.query)」得到 $(@($res.cands).Count) 条，候选列表已刷新为 $($merged.Count) 项 —— 在下拉里挑一个，再按「✓ 套用这个候选」"
    }
}
$btnUseManual.Add_Click($useManualHandler)
# 回车即生效，省一次点击
$txtManual.Add_KeyDown({ if ($_.KeyCode -eq [Windows.Forms.Keys]::Enter) { $_.SuppressKeyPress = $true; & $useManualHandler } })

$btnOpenSrc.Add_Click({
    if ($grid.CurrentRow -eq $null -or $grid.CurrentRow.Tag -eq $null) { Say "先在左边选一行"; return }
    $srcPath = $grid.CurrentRow.Tag.源
    if (-not (Show-InFileManager $srcPath)) { Say "打不开源文件位置（文件可能已不在原位）" }
})

$btnApplyCand.Add_Click({
    if ($grid.CurrentRow -eq $null -or $grid.CurrentRow.Tag -eq $null) { Say "先在左边选一行"; return }
    $curRow = $grid.CurrentRow.Tag
    if (-not $curRow.候选) { Say "这一行不需要选候选（字幕会跟随主视频）"; return }
    $picked = Get-HighlightedCand
    if (-not $picked) { Say "先在右边候选列表里选一项"; return }

    $rememberIdx = $grid.CurrentRow.Index
    # 改名 + 置信度 + 勾选一律走引擎，四个界面行为一致
    $res = Set-PlanCandidate $script:Plan $curRow $picked -Manual:$script:ManualPick
    if ($res.Error) { Say $res.Error; return }

    Fill-Grid
    if ($rememberIdx -lt $grid.Rows.Count) {
        $grid.CurrentCell = $grid.Rows[$rememberIdx].Cells[2]
        Show-Detail
    }
    if ($res.Same) {
        Say "已确认 tmdb-$($picked.id)，$($res.Changed) 条置为高置信并勾选"
    } else {
        Say "已把 $($res.Changed) 条改到「$($res.NewFolder)」并勾选"
    }
})

$btnGo.Add_Click({
    $sel = @()
    for ($i = 0; $i -lt $grid.Rows.Count; $i++) {
        if ($grid.Rows[$i].Cells[0].Value) {
            $r = $grid.Rows[$i].Tag
            $r.新路径 = Join-Path $script:Root $grid.Rows[$i].Cells[3].Value   # 采纳手工编辑
            $sel += $r
        }
    }
    if ($sel.Count -eq 0) { [Windows.Forms.MessageBox]::Show("没有勾选任何条目。", "提示") | Out-Null; return }

    $err = Test-IntakePlan $sel
    if ($err) {
        [Windows.Forms.MessageBox]::Show((($err | Select-Object -First 25) -join "`r`n"), "校验失败 $($err.Count) 项，未做任何改动", "OK", "Error") | Out-Null
        return
    }
    if ([Windows.Forms.MessageBox]::Show("将移动 $($sel.Count) 个文件并归位。`r`n执行后会生成撤销脚本。`r`n`r`n继续？", "确认执行", "YesNo", "Question") -ne "Yes") { return }

    Say "正在入库…"; $btnGo.Enabled = $false
    try {
        $res = Invoke-IntakePlan $sel
        $msg = "入库 $($res.Moved) 个文件。"
        if ($res.Undo)   { $msg += "`r`n撤销脚本: $($res.Undo)" }
        if ($res.Errors) { $msg += "`r`n`r`n失败:`r`n" + (($res.Errors | Select-Object -First 15) -join "`r`n") }
        $msg += "`r`n`r`n" + (Start-PlexScan)
        [Windows.Forms.MessageBox]::Show($msg, "完成", "OK", "Information") | Out-Null
        Say "入库完成，建议切到「修匹配」页签跑一次"
        $script:Plan = @(); Fill-Grid
        Load-UndoList
    } catch {
        [Windows.Forms.MessageBox]::Show($_.Exception.Message, "执行出错", "OK", "Error") | Out-Null
    } finally { $btnGo.Enabled = $true }
})

# ================= 页签 2：修匹配 =================
$tab2 = New-Object Windows.Forms.TabPage; $tab2.Text = "修匹配"; $tab2.Padding = New-Object Windows.Forms.Padding(8)
[void]$tabs.TabPages.Add($tab2)

$btnBar2 = New-Bar 40
$btnFixScan = New-Btn "查找未匹配条目" 130 28
$btnFixGo   = New-Btn "一键强制匹配"   130 28
$btnFixGo.BackColor = [Drawing.Color]::FromArgb(0, 120, 212); $btnFixGo.ForeColor = [Drawing.Color]::White; $btnFixGo.FlatStyle = "Flat"
$btnLang    = New-Btn "库语言改简体"   120 28
$btnBar2.Controls.AddRange([Windows.Forms.Control[]]@($btnFixScan, $btnFixGo, $btnLang))

$lblFixTip = New-Object Windows.Forms.Label
$lblFixTip.Text = "这台服务器的 Plex 自动匹配不落库（剧集条目会挂在 agents.none），每次新增后在这里强制匹配一次。"
$lblFixTip.Dock = "Top"; $lblFixTip.Height = 26; $lblFixTip.ForeColor = [Drawing.Color]::DimGray

$grid2 = New-Object Windows.Forms.DataGridView
$grid2.Dock = "Fill"; $grid2.AllowUserToAddRows = $false; $grid2.RowHeadersVisible = $false
$grid2.SelectionMode = "FullRowSelect"; $grid2.EditMode = "EditOnEnter"

# Fill 先加（见上方停靠顺序说明）
$tab2.Controls.Add($grid2)
$tab2.Controls.Add($btnBar2)
$tab2.Controls.Add($lblFixTip)

Add-Col $grid2 (New-Object Windows.Forms.DataGridViewCheckBoxColumn) "☑"             34  $false
Add-Col $grid2 (New-Object Windows.Forms.DataGridViewTextBoxColumn)  "库"             90  $true
Add-Col $grid2 (New-Object Windows.Forms.DataGridViewTextBoxColumn)  "当前标题"       300 $true
Add-Col $grid2 (New-Object Windows.Forms.DataGridViewTextBoxColumn)  "TMDB 建议匹配"  340 $true
Add-Col $grid2 (New-Object Windows.Forms.DataGridViewTextBoxColumn)  "候选数"         60  $true

$btnFixScan.Add_Click({
    Say "正在查询 Plex 未匹配条目…"; $btnFixScan.Enabled = $false
    try {
        $items = @(Get-PlexUnmatched)
        $grid2.Rows.Clear()
        if ($items.Count -eq 0) { Say "很好，没有未匹配的条目"; return }
        $i = 0
        foreach ($it in $items) {
            $i++; Say "查询候选 $i / $($items.Count)…"
            $it = Resolve-PlexMatch $it
            $ri = $grid2.Rows.Add(($it.建议guid -ne ""), $it.库, "$($it.标题) ($($it.年份))", $it.建议, $it.候选数)
            $grid2.Rows[$ri].Tag = $it
        }
        $script:Fix = $items
        Say "找到 $($items.Count) 条未匹配"
    } catch {
        [Windows.Forms.MessageBox]::Show($_.Exception.Message, "查询出错", "OK", "Error") | Out-Null
    } finally { $btnFixScan.Enabled = $true }
})

$btnFixGo.Add_Click({
    $ok = 0; $ng = 0
    for ($i = 0; $i -lt $grid2.Rows.Count; $i++) {
        if (-not $grid2.Rows[$i].Cells[0].Value) { continue }
        Say "匹配 $($i+1) / $($grid2.Rows.Count)…"
        if (Set-PlexMatch $grid2.Rows[$i].Tag) { $ok++ } else { $ng++ }
    }
    [Windows.Forms.MessageBox]::Show("成功 $ok 条，失败 $ng 条。", "强制匹配完成", "OK", "Information") | Out-Null
    Say "强制匹配完成：成功 $ok / 失败 $ng"
})

$btnLang.Add_Click({
    if ([Windows.Forms.MessageBox]::Show("把所有库的元数据语言改为中文（简体）？`r`n改完需要在 Plex 里刷新元数据才会生效。", "确认", "YesNo", "Question") -ne "Yes") { return }
    [Windows.Forms.MessageBox]::Show((Set-PlexLibraryLanguage "zh-CN"), "结果", "OK", "Information") | Out-Null
})

# ================= 页签 3：撤销 =================
$tab3 = New-Object Windows.Forms.TabPage; $tab3.Text = "撤销"; $tab3.Padding = New-Object Windows.Forms.Padding(8)
[void]$tabs.TabPages.Add($tab3)

$top3 = New-Bar 40
$btnUndoRefresh = New-Btn "刷新列表" 90 28
$btnUndoRun     = New-Btn "执行选中的撤销" 130 28
$top3.Controls.AddRange([Windows.Forms.Control[]]@($btnUndoRefresh, $btnUndoRun))

$lstUndo = New-Object Windows.Forms.ListBox; $lstUndo.Dock = "Fill"
# Fill 先加（见上方停靠顺序说明）
$tab3.Controls.Add($lstUndo)
$tab3.Controls.Add($top3)

function Load-UndoList {
    $lstUndo.Items.Clear()
    if (-not (Test-Path -LiteralPath $script:Tools)) { return }
    foreach ($f in @(Get-ChildItem -LiteralPath $script:Tools -Filter "undo-*.ps1" -File | Sort-Object LastWriteTime -Descending)) {
        [void]$lstUndo.Items.Add($f.Name)
    }
}

$btnUndoRefresh.Add_Click({ Load-UndoList })
$btnUndoRun.Add_Click({
    if ($lstUndo.SelectedItem -eq $null) { return }
    $f = Join-Path $script:Tools $lstUndo.SelectedItem
    if ([Windows.Forms.MessageBox]::Show("执行 $($lstUndo.SelectedItem)？`r`n会把这次入库的文件全部移回原位。", "确认撤销", "YesNo", "Warning") -ne "Yes") { return }
    Say "正在撤销…"
    $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $f 2>&1 | Out-String
    [Windows.Forms.MessageBox]::Show($out, "撤销结果", "OK", "Information") | Out-Null
    Say "撤销完成"
})

# ================= 页签 4：设置 =================
$tab4 = New-Object Windows.Forms.TabPage; $tab4.Text = "设置"; $tab4.Padding = New-Object Windows.Forms.Padding(12)
[void]$tabs.TabPages.Add($tab4)

$setPanel = New-Object Windows.Forms.TableLayoutPanel
$setPanel.Dock = "Fill"; $setPanel.ColumnCount = 3; $setPanel.AutoScroll = $true
[void]$setPanel.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Absolute, 150)))
[void]$setPanel.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Percent, 100)))
[void]$setPanel.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Absolute, 110)))
$tab4.Controls.Add($setPanel)

$script:setRow = 0
function Add-SetRow($labelText, $control, $button) {
    $lb = New-Object Windows.Forms.Label
    $lb.Text = $labelText; $lb.Dock = "Fill"; $lb.TextAlign = "MiddleLeft"
    $setPanel.Controls.Add($lb, 0, $script:setRow)
    if ($control) { $control.Dock = "Fill"; $control.Margin = New-Object Windows.Forms.Padding(0, 4, 0, 4); $setPanel.Controls.Add($control, 1, $script:setRow) }
    if ($button)  { $button.Dock  = "Fill"; $button.Margin  = New-Object Windows.Forms.Padding(4, 4, 0, 4); $setPanel.Controls.Add($button, 2, $script:setRow) }
    [void]$setPanel.RowStyles.Add((New-Object Windows.Forms.RowStyle([Windows.Forms.SizeType]::Absolute, 34)))
    $script:setRow++
}

$txtRoot   = New-Object Windows.Forms.TextBox
$btnPick   = New-Object Windows.Forms.Button; $btnPick.Text = "浏览…"; $btnPick.FlatStyle = "Flat"
$txtKey    = New-Object Windows.Forms.TextBox
$btnGetKey = New-Object Windows.Forms.Button; $btnGetKey.Text = "去申请"; $btnGetKey.FlatStyle = "Flat"
$txtAnime  = New-Object Windows.Forms.TextBox
$txtTv     = New-Object Windows.Forms.TextBox
$txtMovie  = New-Object Windows.Forms.TextBox
$txtInbox  = New-Object Windows.Forms.TextBox
$txtCats   = New-Object Windows.Forms.TextBox
$txtPlex   = New-Object Windows.Forms.TextBox
$btnOpenData = New-Object Windows.Forms.Button; $btnOpenData.Text = "打开"; $btnOpenData.FlatStyle = "Flat"
$lblData   = New-Object Windows.Forms.TextBox; $lblData.ReadOnly = $true

Add-SetRow "媒体库根目录 *"  $txtRoot  $btnPick
Add-SetRow "TMDB API key *" $txtKey   $btnGetKey
Add-SetRow "动画库文件夹名"   $txtAnime $null
Add-SetRow "剧集库文件夹名"   $txtTv    $null
Add-SetRow "电影库文件夹名"   $txtMovie $null
Add-SetRow "投放区文件夹名"   $txtInbox $null
Add-SetRow "电影分类（逗号分隔，留空=不分类）" $txtCats $null
Add-SetRow "Plex 地址"       $txtPlex  $null
Add-SetRow "配置/私钥存放处"  $lblData  $btnOpenData

$btnSave = New-Object Windows.Forms.Button
$btnSave.Text = "保存设置"; $btnSave.Dock = "Bottom"; $btnSave.Height = 36
$btnSave.BackColor = [Drawing.Color]::FromArgb(0, 120, 212); $btnSave.ForeColor = [Drawing.Color]::White; $btnSave.FlatStyle = "Flat"
$tab4.Controls.Add($btnSave)

$lblSetTip = New-Object Windows.Forms.Label
$lblSetTip.Dock = "Bottom"; $lblSetTip.Height = 46; $lblSetTip.ForeColor = [Drawing.Color]::DimGray
$lblSetTip.Text = "带 * 的两项必填。TMDB key 免费申请，每个使用者要用自己的（TMDB 条款不允许分发 key）。`r`n配置和私钥存在系统用户目录下，不会写进媒体库，也不会进 git 仓库。"
$tab4.Controls.Add($lblSetTip)

function Load-Settings {
    $cfg = Get-IntakeConfig -Reload
    $txtRoot.Text  = $cfg.MediaRoot
    $k = Get-TmdbKey
    $txtKey.Text   = if ($k) { $k } else { "" }
    $txtAnime.Text = $cfg.Libraries.anime
    $txtTv.Text    = $cfg.Libraries.tv
    $txtMovie.Text = $cfg.Libraries.movie
    $txtInbox.Text = $cfg.InboxName
    $txtCats.Text  = (@($cfg.MovieCategories) -join ", ")
    $txtPlex.Text  = $cfg.PlexBaseUrl
    $lblData.Text  = Get-DataDir
}

$btnPick.Add_Click({
    $dlg = New-Object Windows.Forms.FolderBrowserDialog
    $dlg.Description = "选择媒体库根目录（里面应该有 动画 / 剧 / 电影 这些库文件夹）"
    if ($txtRoot.Text -and (Test-Path -LiteralPath $txtRoot.Text)) { $dlg.SelectedPath = $txtRoot.Text }
    if ($dlg.ShowDialog() -eq "OK") { $txtRoot.Text = $dlg.SelectedPath }
})
$btnGetKey.Add_Click({ [void](Open-Url "https://www.themoviedb.org/settings/api") })
$btnOpenData.Add_Click({ [void](Show-InFileManager (Get-DataDir)) })

$btnSave.Add_Click({
    if (-not $txtRoot.Text) { [Windows.Forms.MessageBox]::Show("请先指定媒体库根目录。", "还差一步", "OK", "Warning") | Out-Null; return }
    if (-not (Test-Path -LiteralPath $txtRoot.Text)) { [Windows.Forms.MessageBox]::Show("这个目录不存在：`r`n$($txtRoot.Text)", "路径无效", "OK", "Warning") | Out-Null; return }
    $cfg = Get-IntakeConfig
    $cfg.MediaRoot = $txtRoot.Text.TrimEnd('\', '/')
    $cfg.Libraries.anime = $txtAnime.Text
    $cfg.Libraries.tv    = $txtTv.Text
    $cfg.Libraries.movie = $txtMovie.Text
    $cfg.InboxName       = $txtInbox.Text
    $cfg.PlexBaseUrl     = $txtPlex.Text
    $cfg.MovieCategories = @($txtCats.Text -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    Set-IntakeConfig $cfg | Out-Null
    if ($txtKey.Text.Trim()) { Set-TmdbKey $txtKey.Text | Out-Null }
    Get-IntakeConfig -Reload | Out-Null
    Sync-EngineState | Out-Null
    Initialize-IntakeDirs
    Refresh-KeyLabel
    Load-UndoList
    Say "设置已保存：$(Get-ConfigPath)"
    [Windows.Forms.MessageBox]::Show("已保存。投放区目录也按新配置建好了。", "完成", "OK", "Information") | Out-Null
})

# ================= 页签 5：关于 =================
$tab5 = New-Object Windows.Forms.TabPage; $tab5.Text = "关于"; $tab5.Padding = New-Object Windows.Forms.Padding(14)
[void]$tabs.TabPages.Add($tab5)
$about = New-Object Windows.Forms.TextBox
$about.Multiline = $true; $about.ReadOnly = $true; $about.Dock = "Fill"; $about.ScrollBars = "Vertical"
$about.BackColor = [Drawing.Color]::White
$about.Text = @(
    "$script:AppName  $script:AppVersion"
    "把新下载的影视资源自动识别、按 Plex 规范命名并归位。"
    ""
    "仓库: $script:AppRepo"
    ""
    "--- 许可证 / License ---"
    "Copyright (C) 2026 Notes-Hub-Sharing"
    "本程序是自由软件，依据 GNU 通用公共许可证第 3 版（或更新版本）授权。"
    "本程序不附带任何担保。详见随仓库分发的 LICENSE 文件。"
    ""
    "This program is free software: you can redistribute it and/or modify it"
    "under the terms of the GNU General Public License as published by the"
    "Free Software Foundation, either version 3 of the License, or (at your"
    "option) any later version. This program comes with ABSOLUTELY NO WARRANTY."
    ""
    "--- 数据来源 / Data source ---"
    $script:TmdbNotice
    ""
    "本程序的影视元数据来自 TMDB（themoviedb.org）。TMDB 未对本程序作出"
    "任何形式的认可、认证或批准。使用者需自行申请 TMDB API key。"
) -join "`r`n"
$tab5.Controls.Add($about)

$btnTmdbSite = New-Object Windows.Forms.Button
$btnTmdbSite.Text = "打开 themoviedb.org"; $btnTmdbSite.Dock = "Bottom"; $btnTmdbSite.Height = 32; $btnTmdbSite.FlatStyle = "Flat"
$btnTmdbSite.Add_Click({ [void](Open-Url "https://www.themoviedb.org/") })
$tab5.Controls.Add($btnTmdbSite)

# ---------------- 启动 ----------------
function Refresh-KeyLabel {
    if (Get-TmdbKey) { $lblKey.Text = "✓ TMDB key 已加载"; $lblKey.ForeColor = [Drawing.Color]::SeaGreen }
    else { $lblKey.Text = "⚠ 未配置 TMDB key — 去「设置」页签填"; $lblKey.ForeColor = [Drawing.Color]::Firebrick }
}

Load-Settings
Refresh-KeyLabel
if (Test-IntakeConfigured) {
    Sync-EngineState | Out-Null
    Initialize-IntakeDirs
    $form.Text = "$script:AppName  $script:AppVersion  —  $(Get-MediaRoot)"
} else {
    # 首次运行：没配置就直接跳到设置页并说明，否则新用户打开是一片空白不知道干什么
    $tabs.SelectedTab = $tab4
    Say "首次使用：请先在「设置」里指定媒体库根目录，并填入 TMDB API key"
}
Load-UndoList
Update-Count
$form.Add_Shown({
    # SplitterDistance / Panel2MinSize 必须在控件有实际尺寸后再设
    try {
        $split.SplitterDistance = [int]($split.Width * 0.58)
        $split.Panel1MinSize = 360
        # 420 才装得下右侧那一排按钮和候选信息（原来 300 太窄）
        $split.Panel2MinSize = 420
    } catch { }

    <#
      必须显式把窗口摆出来。

      根目录的 start-gui.vbs 用 WScript.Shell.Run(..., 0, False) 启动，
      那个 0 是 SW_HIDE —— 它进 STARTUPINFO 后会**一并作用于本进程的第一个
      顶层窗口**，于是控制台藏住了，WinForms 主窗口也跟着藏住了：
      进程在跑、任务栏没有、屏幕上什么都没有。实测 IsWindowVisible 返回 False。
      在 Shown 里恢复一次就好（直接双击 .ps1 运行时这几行是无害的空操作）。
    #>
    try {
        $form.WindowState = [Windows.Forms.FormWindowState]::Normal
        $form.Visible = $true
        $form.Activate()
        $form.BringToFront()
    } catch { }
})
[void]$form.ShowDialog()
