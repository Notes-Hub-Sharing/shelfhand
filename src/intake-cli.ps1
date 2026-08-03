<#
  shelfhand — intake-cli.ps1（终端界面，全平台）

  Copyright (C) 2026 Notes-Hub-Sharing
  本程序是自由软件，依据 GNU GPL v3 或更新版本授权，不附带任何担保。详见 LICENSE。
  This program is free software under the GNU GPL v3 or later.
  It comes with ABSOLUTELY NO WARRANTY. See LICENSE.

  This program uses TMDB and the TMDB APIs but is not endorsed,
  certified, or otherwise approved by TMDB.

  零依赖、菜单驱动。不带参数启动就是交互菜单，不需要记命令。
  也支持非交互参数供脚本化/无人值守使用：
      -Scan       只扫描并打印计划
      -Execute    扫描后执行高置信项
      -FixMatch   强制匹配 Plex 里未匹配的条目
      -Undo <文件> 执行指定的撤销脚本
      -About      许可证与数据来源声明
#>
[CmdletBinding()]
param(
    [switch]$Scan,
    [switch]$Execute,
    [switch]$FixMatch,
    [string]$Undo,
    [switch]$About,
    [switch]$Yes          # 非交互模式下跳过确认
)

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here "intake-core.ps1")

$script:AppName    = "shelfhand"
$script:AppVersion = "0.1.0"
$script:AppRepo    = "https://github.com/Notes-Hub-Sharing/shelfhand"
$script:TmdbNotice = "This program uses TMDB and the TMDB APIs but is not endorsed, certified, or otherwise approved by TMDB."

# 终端里必须显式设 UTF-8，否则 Windows 控制台会把中文输出成乱码
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

$script:Plan  = @()
$script:Skips = @()

# ---------------- 输出helpers ----------------
function Line([string]$ch = "-", [int]$n = 72) { Write-Host ($ch * $n) -ForegroundColor DarkGray }
function Title([string]$t) { Write-Host ""; Line "="; Write-Host "  $t" -ForegroundColor Cyan; Line "=" }
function Ok([string]$t)    { Write-Host $t -ForegroundColor Green }
function Warn([string]$t)  { Write-Host $t -ForegroundColor Yellow }
function Bad([string]$t)   { Write-Host $t -ForegroundColor Red }
function Dim([string]$t)   { Write-Host $t -ForegroundColor DarkGray }

function Show-About {
    Title "$script:AppName  $script:AppVersion"
    Write-Host "把新下载的影视资源自动识别、按 Plex 规范命名并归位。"
    Write-Host "仓库: $script:AppRepo"
    Write-Host ""
    Write-Host "许可证 / License" -ForegroundColor Cyan
    Write-Host "  Copyright (C) 2026 Notes-Hub-Sharing"
    Write-Host "  本程序是自由软件，依据 GNU GPL 第 3 版（或更新版本）授权，不附带任何担保。"
    Write-Host "  This program is free software under the GNU GPL v3 or later,"
    Write-Host "  and comes with ABSOLUTELY NO WARRANTY. See the LICENSE file."
    Write-Host ""
    Write-Host "数据来源 / Data source" -ForegroundColor Cyan
    Write-Host "  $script:TmdbNotice"
    Write-Host "  影视元数据来自 TMDB（themoviedb.org）。使用者需自行申请 TMDB API key。"
    Write-Host ""
}

function Show-Env {
    $cfg = Get-IntakeConfig
    $plat = if ($script:PlatIsWin) { "Windows" } elseif ($script:PlatIsMac) { "macOS" } else { "Linux" }
    Dim "平台 $plat / PowerShell $($PSVersionTable.PSVersion)"
    if ($cfg.MediaRoot) { Dim "媒体库 $($cfg.MediaRoot)" } else { Warn "媒体库 尚未配置" }
    if (Get-TmdbKey) { Dim "TMDB key 已配置" } else { Warn "TMDB key 未配置（只能处理名字里已写 {tmdb-123} 的条目）" }
    if (-not $script:PlatIsWin) {
        Dim "提示 非 Windows 平台无强制文件锁，请等下载完全结束后再扫描"
    }
}

# ---------------- 扫描 ----------------
function Do-Scan {
    if (-not (Test-IntakeConfigured)) { Bad "尚未配置媒体库根目录，请先用菜单 6) 设置"; return }
    Title "扫描投放区"
    Dim "投放区: $(Get-InboxDir)"
    Write-Host ""
    $last = ""
    $res = New-IntakePlan -OnProgress {
        param($p)
        $txt = "  [{0}] {1}/{2} {3}" -f $p.stage, $p.current, $p.total, $p.message
        if ($txt -ne $script:last) { Write-Host "`r$($txt.PadRight(78))" -NoNewline; $script:last = $txt }
    }
    Write-Host "`r$(' ' * 78)`r" -NoNewline
    $script:Plan  = @($res.Rows)
    $script:Skips = @($res.Skips)

    $hi = @($script:Plan | Where-Object { $_.置信度 -eq '高' }).Count
    $lo = $script:Plan.Count - $hi
    Ok "共 $($script:Plan.Count) 条：高置信 $hi 条，需人工确认 $lo 条"
    if ($script:Skips.Count) {
        Write-Host ""
        Warn "被跳过 $($script:Skips.Count) 项："
        $script:Skips | ForEach-Object { Write-Host "  - $_" }
    }
    if ($script:Plan.Count) { Write-Host ""; Show-PlanTable }
}

function Show-PlanTable {
    $root = (Get-MediaRoot)
    $i = 0
    Line
    Write-Host ("  {0,-3} {1,-3} {2,-4} {3,-4} {4}" -f "#", "勾", "类型", "置信", "目标路径")
    Line
    foreach ($r in $script:Plan) {
        $i++
        $rel = $r.新路径
        if ($root -and $rel.StartsWith($root)) { $rel = $rel.Substring($root.Length).TrimStart('\', '/') }
        $color = if ($r.置信度 -eq '高') { "Green" } else { "Yellow" }
        Write-Host ("  {0,-3} " -f $i) -NoNewline
        Write-Host ("{0,-3} " -f $(if ($r.选中) { "√" } else { " " })) -NoNewline -ForegroundColor Green
        Write-Host ("{0,-4} " -f $r.类型) -NoNewline
        Write-Host ("{0,-4} " -f $r.置信度) -NoNewline -ForegroundColor $color
        Write-Host $rel
    }
    Line
}

# 勾选 / 取消勾选。执行时筛的是「选中」，所以需要一个能改它的入口。
function Do-Toggle {
    if (-not $script:Plan.Count) { Warn "还没有计划，先跑 1) 扫描"; return }
    Show-PlanTable
    Dim "  输编号切换勾选状态（可用逗号分隔多个）；a = 全选；n = 全不选；回车返回"
    $ans = Read-Host "  选择"
    if (-not $ans) { return }
    if ($ans -eq 'a') { foreach ($r in $script:Plan) { $r.选中 = $true };  Ok "  已全选"; Show-PlanTable; return }
    if ($ans -eq 'n') { foreach ($r in $script:Plan) { $r.选中 = $false }; Ok "  已全不选"; Show-PlanTable; return }
    foreach ($tok in @($ans -split ',')) {
        $t = $tok.Trim()
        if ($t -notmatch '^\d+$') { Bad "  看不懂「$t」"; continue }
        $n = [int]$t
        if ($n -lt 1 -or $n -gt $script:Plan.Count) { Bad "  编号 $n 超出范围"; continue }
        $script:Plan[$n - 1].选中 = -not $script:Plan[$n - 1].选中
    }
    Show-PlanTable
}

<#
  逐条确认。

  -All 时连高置信项也过一遍 —— 高置信不代表不能改：
  「TMDB 唯一候选」和「名字里写了 tmdb-ID」这两类行也是高置信，
  但候选列表里只有一项，只能靠重新搜索换掉。
#>
function Do-Confirm([switch]$All) {
    if (-not $script:Plan.Count) { Warn "还没有计划，先跑 1) 扫描"; return }
    $todo = if ($All) {
        @($script:Plan | Where-Object { $_.候选 })
    } else {
        @($script:Plan | Where-Object { $_.置信度 -ne '高' -and $_.候选 })
    }
    if (-not $todo.Count) {
        if ($All) { Ok "没有可确认的条目" }
        else { Ok "没有需要确认的低置信项（想连高置信一起看，用 2a）" }
        return
    }

    Title $(if ($All) { "逐条确认 —— 全部 $($todo.Count) 项" } else { "逐条确认（$($todo.Count) 项需人工判断）" })
    foreach ($row in $todo) {
        Write-Host ""
        Line "="
        Write-Host "  源文件: $(Split-Path $row.源 -Leaf)"
        Write-Host "  置信度: $($row.置信度)   $($row.说明)" -ForegroundColor $(if ($row.置信度 -eq '高') { "Green" } else { "Yellow" })
        Line "="
        # 判内容不判长度：@($null).Count 是 1，长度判断兜不住缺失的 all
        $all = @($row.候选.all)
        if (-not $all -or -not $all[0]) { $all = @($row.候选) }
        for ($k = 0; $k -lt $all.Count; $k++) {
            $c = $all[$k]
            $mark = if ($c.id -eq $row.候选.id) { "*" } else { " " }
            $t = $c.zh
            if ($c.orig -and $c.orig -ne $c.zh) { $t = "$($c.zh) / $($c.orig)" }
            Write-Host ("  {0}{1,2}) {2}  ({3})  {4} 票" -f $mark, ($k + 1), $t, $c.year, $c.votes)
            Dim  ("       $($c.url)")
        }
        if ($all.Count -eq 1) {
            Dim "  （只有一个候选 —— 要换成别的，直接输关键词重新搜）"
        }
        Write-Host ""
        Dim "  * = 当前选定。输入编号选候选；粘 TMDB 链接/ID 直接指定；输关键词重新搜；回车跳过；q 结束"
        $ans = Read-Host "  选择"
        if ($ans -eq 'q') { break }
        if (-not $ans) { continue }

        if ($ans -match '^\d+$' -and [int]$ans -ge 1 -and [int]$ans -le $all.Count) {
            Apply-Candidate $row $all[[int]$ans - 1]
            continue
        }

        $res = Resolve-CandidateInput $row $ans
        if ($res.mode -eq 'none') { Bad "  $($res.error)"; continue }
        if ($res.mode -eq 'id') {
            [void](Merge-RowCandidates $row @($res.cand))
            Apply-Candidate $row $res.cand -Manual
            continue
        }
        # 关键词重搜：换掉候选列表并就地让用户从新列表里挑
        $merged = @(Merge-RowCandidates $row $res.cands)
        Ok "  搜「$($res.query)」得到 $(@($res.cands).Count) 条，候选列表已刷新为 $($merged.Count) 项："
        for ($k = 0; $k -lt $merged.Count; $k++) {
            $c = $merged[$k]
            $t = $c.zh
            if ($c.orig -and $c.orig -ne $c.zh) { $t = "$($c.zh) / $($c.orig)" }
            Write-Host ("   {0,2}) {1}  ({2})  {3} 票" -f ($k + 1), $t, $c.year, $c.votes)
            Dim  ("       $($c.url)")
        }
        $ans2 = Read-Host "  输编号选一个（回车跳过）"
        if ($ans2 -match '^\d+$' -and [int]$ans2 -ge 1 -and [int]$ans2 -le $merged.Count) {
            Apply-Candidate $row $merged[[int]$ans2 - 1] -Manual
        } else {
            Warn "  未选择，这一条保持原样"
        }
    }
    Write-Host ""
    Show-PlanTable
}

# 套用候选：改名/置信度/勾选全走引擎，四个界面行为一致
function Apply-Candidate($Row, $Picked, [switch]$Manual) {
    $res = Set-PlanCandidate $script:Plan $Row $Picked -Manual:$Manual
    if ($res.Error) { Bad "  $($res.Error)"; return }
    $why = if ($Manual) { "手动指定" } else { "人工确认" }
    if ($res.Same) { Ok "  已$why tmdb-$($Picked.id)，$($res.Changed) 条置为高置信并勾选" }
    else { Ok "  已$why tmdb-$($Picked.id)，$($res.Changed) 条改到「$($res.NewFolder)」" }
}

# ---------------- 执行 ----------------
function Do-Execute([switch]$NoAsk) {
    if (-not $script:Plan.Count) { Warn "还没有计划，先跑 1) 扫描"; return }
    # 以前这里筛的是「置信度 -eq 高」，而 GUI/网页筛的是「选中」——
    # 同一份计划在两个界面下会执行不同的条目。统一到 选中。
    # （New-PlanRow 里高置信默认就是勾上的，所以刚扫完的行为不变。）
    $sel = @($script:Plan | Where-Object { $_.选中 })
    if (-not $sel.Count) { Warn "没有勾选任何条目。用 2) 确认，或 3) 勾选/取消勾选"; return }

    Title "执行入库"
    Write-Host "将移动 $($sel.Count) 个文件（只处理已勾选项）"
    $err = Test-IntakePlan $sel
    if ($err) {
        Bad "校验失败 $($err.Count) 项，未做任何改动："
        $err | Select-Object -First 20 | ForEach-Object { Write-Host "  $_" }
        return
    }
    if (-not $NoAsk) {
        $a = Read-Host "确认执行？(y/N)"
        if ($a -notmatch '^[yY]') { Warn "已取消"; return }
    }
    $res = Invoke-IntakePlan $sel -OnProgress {
        param($p)
        Write-Host ("`r  移动 {0}/{1} " -f $p.current, $p.total).PadRight(40) -NoNewline
    }
    Write-Host ""
    Ok "入库 $($res.Moved) 个文件"
    if ($res.Errors) { Bad "失败："; $res.Errors | ForEach-Object { Write-Host "  $_" } }
    if ($res.Undo)   { Dim "撤销脚本: $($res.Undo)" }
    Write-Host ""
    Write-Host (Start-PlexScan)
    Write-Host ""
    Warn "建议接着跑 4) 修匹配 —— 有些 Plex 服务器扫描后不会自动落库元数据"
    $script:Plan = @()
}

# ---------------- 修匹配 ----------------
function Do-FixMatch([switch]$NoAsk) {
    Title "修匹配"
    Dim "列出 Plex 里未匹配到元数据的条目，逐个强制匹配"
    if (-not (Get-PlexToken)) { Bad "读不到 Plex token。Windows 看注册表，Linux 看 Preferences.xml（可在设置里指定路径）"; return }
    Write-Host "正在查询…"
    $items = @(Get-PlexUnmatched)
    if (-not $items.Count) { Ok "很好，没有未匹配的条目"; return }

    $i = 0
    foreach ($it in $items) {
        $i++
        Write-Host ("`r  拉取候选 {0}/{1} " -f $i, $items.Count).PadRight(40) -NoNewline
        [void](Resolve-PlexMatch $it)
    }
    Write-Host ""
    Line
    $i = 0
    foreach ($it in $items) {
        $i++
        Write-Host ("  {0,-3} [{1}] {2} ({3})" -f $i, $it.库, $it.标题, $it.年份)
        Write-Host ("       -> {0}   候选数 {1}" -f $it.建议, $it.候选数) -ForegroundColor Green
    }
    Line
    if (-not $NoAsk) {
        $a = Read-Host "全部按建议强制匹配？(y/N)"
        if ($a -notmatch '^[yY]') { Warn "已取消"; return }
    }
    $ok = 0; $ng = 0
    foreach ($it in $items) { if (Set-PlexMatch $it) { $ok++ } else { $ng++ } }
    Ok "成功 $ok 条，失败 $ng 条"
}

# ---------------- 撤销 ----------------
function Do-Undo([string]$File) {
    Title "撤销"
    $dir = Get-DataDir
    $files = @(Get-ChildItem -LiteralPath $dir -Filter "undo-*.ps1" -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    if ($File) {
        $target = if (Test-Path -LiteralPath $File) { $File } else { Join-Path $dir $File }
        if (-not (Test-Path -LiteralPath $target)) { Bad "找不到 $target"; return }
    } else {
        if (-not $files.Count) { Warn "没有撤销脚本（$dir）"; return }
        for ($k = 0; $k -lt $files.Count; $k++) {
            Write-Host ("  {0,2}) {1}   {2:yyyy-MM-dd HH:mm}" -f ($k + 1), $files[$k].Name, $files[$k].LastWriteTime)
        }
        $a = Read-Host "选编号（回车取消）"
        if (-not $a) { return }
        if ($a -notmatch '^\d+$' -or [int]$a -lt 1 -or [int]$a -gt $files.Count) { Bad "编号无效"; return }
        $target = $files[[int]$a - 1].FullName
    }
    Warn "将把那次入库的文件全部移回投放区：$target"
    $a = Read-Host "确认？(y/N)"
    if ($a -notmatch '^[yY]') { Warn "已取消"; return }
    $shell = if ($script:PlatIsWin) { "powershell" } else { "pwsh" }
    & $shell -NoProfile -File $target
}

# ---------------- 设置 ----------------
function Do-Settings {
    Title "设置"
    $cfg = Get-IntakeConfig -Reload
    Write-Host "回车＝保留当前值"
    Write-Host ""
    Write-Host "  配置文件: $(Get-ConfigPath)"
    Write-Host ""

    $v = Read-Host "媒体库根目录 [$($cfg.MediaRoot)]"
    if ($v) {
        if (-not (Test-Path -LiteralPath $v)) { Bad "目录不存在，保留原值" } else { $cfg.MediaRoot = $v.TrimEnd('\', '/') }
    }
    $cur = if (Get-TmdbKey) { "已设置（回车保留）" } else { "未设置" }
    Write-Host "TMDB key 免费申请: https://www.themoviedb.org/settings/api"
    $v = Read-Host "TMDB API key [$cur]"
    if ($v) { Set-TmdbKey $v | Out-Null }

    $v = Read-Host "动画库文件夹名 [$($cfg.Libraries.anime)]"; if ($v) { $cfg.Libraries.anime = $v }
    $v = Read-Host "剧集库文件夹名 [$($cfg.Libraries.tv)]";    if ($v) { $cfg.Libraries.tv    = $v }
    $v = Read-Host "电影库文件夹名 [$($cfg.Libraries.movie)]"; if ($v) { $cfg.Libraries.movie = $v }
    $v = Read-Host "投放区文件夹名 [$($cfg.InboxName)]";       if ($v) { $cfg.InboxName       = $v }
    $v = Read-Host "电影分类，逗号分隔，输入 - 表示不分类 [$(@($cfg.MovieCategories) -join ', ')]"
    if ($v -eq '-') { $cfg.MovieCategories = @() }
    elseif ($v)     { $cfg.MovieCategories = @($v -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    $v = Read-Host "Plex 地址 [$($cfg.PlexBaseUrl)]"; if ($v) { $cfg.PlexBaseUrl = $v }
    if (-not $script:PlatIsWin) {
        $v = Read-Host "Plex Preferences.xml 路径（留空用默认）[$($cfg.PlexPrefsPath)]"
        if ($v) { $cfg.PlexPrefsPath = $v }
    }

    Set-IntakeConfig $cfg | Out-Null
    Get-IntakeConfig -Reload | Out-Null
    Sync-EngineState | Out-Null
    Initialize-IntakeDirs
    Ok "已保存：$(Get-ConfigPath)"
    Dim "投放区已按新配置建好：$(Get-InboxDir)"
}

# ---------------- 非交互入口 ----------------
if ($About)   { Show-About; exit 0 }
if ($Undo)    { Do-Undo $Undo; exit 0 }
if ($FixMatch){ Do-FixMatch -NoAsk:$Yes; exit 0 }
if ($Scan)    { Do-Scan; exit 0 }
if ($Execute) { Do-Scan; Do-Execute -NoAsk:$Yes; exit 0 }

# ---------------- 交互菜单 ----------------
while ($true) {
    Title "$script:AppName  $script:AppVersion"
    Show-Env
    Write-Host ""
    Write-Host "  1) 扫描投放区"
    Write-Host "  2) 逐条确认需要人工判断的项  " -NoNewline
    if ($script:Plan.Count) {
        $lo = @($script:Plan | Where-Object { $_.置信度 -ne '高' }).Count
        Write-Host "（待确认 $lo 条）" -ForegroundColor Yellow
    } else { Write-Host "" }
    Write-Host " 2a) 逐条过一遍全部（高置信也能改）" -ForegroundColor DarkGray
    Write-Host "  3) 勾选 / 取消勾选某一条"
    Write-Host "  4) 执行入库  " -NoNewline
    if ($script:Plan.Count) {
        $hi = @($script:Plan | Where-Object { $_.选中 }).Count
        Write-Host "（已勾选 $hi 条）" -ForegroundColor Green
    } else { Write-Host "" }
    Write-Host "  5) 修匹配（Plex 元数据没落库时用）"
    Write-Host "  6) 撤销之前的入库"
    Write-Host "  7) 设置"
    Write-Host "  8) 关于 / 许可证"
    Write-Host "  0) 退出"
    Write-Host ""
    $c = Read-Host "选择"
    switch ($c) {
        '1'  { Do-Scan }
        '2'  { Do-Confirm }
        '2a' { Do-Confirm -All }
        '2A' { Do-Confirm -All }
        '3'  { Do-Toggle }
        '4'  { Do-Execute }
        '5'  { Do-FixMatch }
        '6'  { Do-Undo "" }
        '7'  { Do-Settings }
        '8'  { Show-About }
        '0'  { Write-Host "再见"; exit 0 }
        default { Warn "请输入 0-8 或 2a" }
    }
    Write-Host ""
    [void](Read-Host "按回车继续")
}
