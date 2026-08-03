<#
  shelfhand — 配置外置 / 跨平台 / 进度回调 的验证
  Copyright (C) 2026 Notes-Hub-Sharing — GPL-3.0，详见 LICENSE

  全平台可跑，TMDB 打桩，不需要 API key。
#>
$ErrorActionPreference = "Stop"
$core = Join-Path (Split-Path -Parent $PSScriptRoot) "src/intake-core.ps1"
. $core

$global:Fails = 0
function A([string]$desc, $cond, [string]$extra) {
    if ($cond) { Write-Output "  PASS  $desc" } else { Write-Output "  FAIL  $desc   $extra"; $global:Fails++ }
}

$tmp  = [IO.Path]::GetTempPath()
$sand = Join-Path $tmp ("pmi-test-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
$fakeRoot = Join-Path $sand "FakeMedia"
$fakeCfg  = Join-Path $sand "config.json"

Write-Output "沙箱: $sand"
Write-Output "平台: IsWin=$($script:PlatIsWin)  IsMacOS=$($script:PlatIsMac)  PS=$($PSVersionTable.PSVersion)"
Write-Output ""

# ---- 造假媒体库 + 假配置，用环境变量指过去，绝不碰真实配置 ----
foreach ($d in @("动画", "剧", "电影/欧美电影")) {
    New-Item -ItemType Directory -Path (Join-Path $fakeRoot $d) -Force | Out-Null
}
$cfg = Get-DefaultConfig
$cfg.MediaRoot = $fakeRoot
$cfg | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $fakeCfg -Encoding UTF8
$env:SHELFHAND_CONFIG = $fakeCfg
Get-IntakeConfig -Reload | Out-Null

Write-Output "===== 平台适配 ====="
A "Get-DataDir 返回存在的目录" (Test-Path -LiteralPath (Get-DataDir)) "$(Get-DataDir)"
if ($script:PlatIsWin) {
    A "Windows: DataDir 在 LOCALAPPDATA 下" ((Get-DataDir) -like "*shelfhand*") "$(Get-DataDir)"
    A "Windows: 路径上限 260" ((Get-MaxPathLength) -eq 260) "$(Get-MaxPathLength)"
} else {
    A "非 Windows: DataDir 在 ~/.config 或 XDG 下" ((Get-DataDir) -like "*shelfhand*") "$(Get-DataDir)"
    A "非 Windows: 路径上限 4096" ((Get-MaxPathLength) -eq 4096) "$(Get-MaxPathLength)"
}
A "Get-PlexBaseUrl 有值且无尾斜杠" ((Get-PlexBaseUrl) -match '^https?://.+[^/]$') "$(Get-PlexBaseUrl)"

Write-Output ""
Write-Output "===== 配置读写 ====="
A "配置已生效 MediaRoot" ((Get-MediaRoot) -eq $fakeRoot) "$(Get-MediaRoot)"
A "Test-IntakeConfigured 为真" (Test-IntakeConfigured)
A "StabilitySampleMs 被填了平台默认值" ((Get-IntakeConfig).StabilitySampleMs -gt 0) "$((Get-IntakeConfig).StabilitySampleMs)"
$expSample = if ($script:PlatIsWin) { 1200 } else { 3000 }
A "采样间隔符合平台预期 ($expSample)" ((Get-IntakeConfig).StabilitySampleMs -eq $expSample) "$((Get-IntakeConfig).StabilitySampleMs)"
A "Inbox 路径由配置派生" ((Get-InboxDir) -eq (Join-Path $fakeRoot "_入库")) "$(Get-InboxDir)"
Initialize-IntakeDirs
A "投放区按配置建好（动画）" (Test-Path -LiteralPath (Join-Path (Get-InboxDir) "动画"))
A "投放区按配置建好（电影/欧美电影）" (Test-Path -LiteralPath (Join-Path (Get-InboxDir) (Join-Path "电影" "欧美电影")))

# 改库名后应随之改变
$cfg2 = Get-IntakeConfig
$cfg2.Libraries.anime = "Anime"
Set-IntakeConfig $cfg2 | Out-Null
Get-IntakeConfig -Reload | Out-Null
Initialize-IntakeDirs
A "改 Libraries.anime 后新目录出现" (Test-Path -LiteralPath (Join-Path (Get-InboxDir) "Anime"))
$cfg2.Libraries.anime = "动画"
Set-IntakeConfig $cfg2 | Out-Null
Get-IntakeConfig -Reload | Out-Null

Write-Output ""
Write-Output "===== TMDB 打桩 + 建计划 + 进度回调 ====="
function Search-Tmdb($Kind, $Query, $YearHint) {
    if ($Kind -eq 'tv' -and $Query -like '*Space Dandy*') {
        return @(@{ id=60874; zh='太空丹迪'; orig='Space Dandy'; year='2014'; kind='tv'
                    poster=$null; overview='stub'; url='https://example.invalid/tv/60874'
                    yearDelta=$null; titleExact=$true; pop=9.8; votes=135 })
    }
    @()
}
function Get-TmdbById($Kind, $Id) { $null }
function Get-TmdbSeasonMap($Id) { if ($Id -eq 60874) { @{ 1 = 13; 2 = 13 } } else { @{ 1 = 99 } } }

$show = Join-Path (Join-Path (Get-InboxDir) "动画") "Space Dandy"
New-Item -ItemType Directory -Path $show -Force | Out-Null
foreach ($n in 1, 14, 26) {
    Set-Content -LiteralPath (Join-Path $show ("[Grp] Space Dandy - {0:00} (BD 1920x1080 x264).mkv" -f $n)) -Value ("x" * $n) -Encoding Ascii
}
# 采样间隔调小，测试别等太久
$cfgFast = Get-IntakeConfig; $cfgFast.StabilitySampleMs = 50; Set-IntakeConfig $cfgFast | Out-Null
Get-IntakeConfig -Reload | Out-Null

$events = New-Object System.Collections.Generic.List[string]
$res = New-IntakePlan -OnProgress { param($p) $events.Add("$($p.stage) $($p.current)/$($p.total)") }
$rows = @($res.Rows)

A "生成了 3 条计划" ($rows.Count -eq 3) "实际 $($rows.Count)"
A "进度回调被调用过" ($events.Count -gt 0) "事件数 $($events.Count)"
A "进度事件含 stage/current/total" ($events[0] -match '^\w+ \d+/\d+$') "$($events[0])"

$sep = [IO.Path]::DirectorySeparatorChar
function TargetOf($leaf) {
    $r = $rows | Where-Object { (Split-Path $_.源 -Leaf) -eq $leaf } | Select-Object -First 1
    if ($r) { $r.新路径 } else { $null }
}
$t1  = TargetOf "[Grp] Space Dandy - 01 (BD 1920x1080 x264).mkv"
$t14 = TargetOf "[Grp] Space Dandy - 14 (BD 1920x1080 x264).mkv"
$t26 = TargetOf "[Grp] Space Dandy - 26 (BD 1920x1080 x264).mkv"

A "01 -> S01E01" ($t1  -match "Season 01.+S01E01\.mkv$") "$t1"
A "14 -> S02E01（跨季拆分仍有效）" ($t14 -match "Season 02.+S02E01\.mkv$") "$t14"
A "26 -> S02E13（跨季拆分仍有效）" ($t26 -match "Season 02.+S02E13\.mkv$") "$t26"
A "目标落在假媒体库内" ($t1.StartsWith($fakeRoot)) "$t1"
A "路径用的是本平台分隔符" ($t1.Contains($sep)) "$t1"
A "校验器无报错" ((Test-IntakePlan $rows).Count -eq 0) "$((Test-IntakePlan $rows) -join '; ')"

Write-Output ""
Write-Output "===== 计划对象可 JSON 序列化（网页 UI 需要）====="
try {
    $json = $rows | ConvertTo-Json -Depth 6
    A "ConvertTo-Json 成功" ($json.Length -gt 100) "长度 $($json.Length)"
    $back = $json | ConvertFrom-Json
    A "往返后条目数不变" (@($back).Count -eq $rows.Count) "$(@($back).Count)"
    A "往返后保留候选信息" ($null -ne (@($back)[0].候选)) ""
} catch { A "ConvertTo-Json 成功" $false $_.Exception.Message }

Write-Output ""
Write-Output "===== 执行 + 撤销 ====="
$exec = Invoke-IntakePlan $rows
A "3 个文件都移动了" ($exec.Moved -eq 3) "实际 $($exec.Moved)"
A "无错误" (-not $exec.Errors) "$($exec.Errors -join '; ')"
A "生成了 undo 脚本" ($exec.Undo -and (Test-Path -LiteralPath $exec.Undo)) "$($exec.Undo)"
A "undo 脚本落在 DataDir（不在媒体库里）" ($exec.Undo.StartsWith((Get-DataDir))) "$($exec.Undo)"
A "S02E13 就位" (Test-Path -LiteralPath $t26) "$t26"
A "投放区已清空" (@(Get-ChildItem -LiteralPath (Get-InboxDir) -Recurse -File).Count -eq 0)

# 用 $PSHOME 定位当前解释器，不依赖 PATH 上有 pwsh
# （Linux 上 pwsh 常装在 ~/.local 之类不在 PATH 的地方）
$shell = if ($script:PlatIsWin) { "powershell" } else { Join-Path $PSHOME "pwsh" }
$undoOut = & $shell -NoProfile -File $exec.Undo 2>&1 | Out-String
A "撤销后文件回到投放区" (@(Get-ChildItem -LiteralPath (Get-InboxDir) -Recurse -File).Count -eq 3) "撤销输出: $($undoOut.Trim())"

Write-Output ""
Write-Output "===== MovieCategories 为空时电影直接落库根 ====="
# 必须用一个全新的库根来验：前面已经用默认 5 个分类建过目录了，
# 把配置改成 [] 并不会（也不应该）去删已存在的目录。
$fresh = Join-Path $sand "FreshMedia"
New-Item -ItemType Directory -Path $fresh -Force | Out-Null
$cfg3 = Get-IntakeConfig
$cfg3.MediaRoot = $fresh
$cfg3.MovieCategories = @()
Set-IntakeConfig $cfg3 | Out-Null
Get-IntakeConfig -Reload | Out-Null
Initialize-IntakeDirs
$mvInbox = Join-Path (Get-InboxDir) "电影"
A "不分类时电影库根仍会建出来" (Test-Path -LiteralPath $mvInbox)
A "不创建任何分类子目录" (@(Get-ChildItem -LiteralPath $mvInbox -Directory).Count -eq 0) "$(@(Get-ChildItem -LiteralPath $mvInbox -Directory).Name -join ',')"

# 不分类时电影应直接落在 <库根>\电影\<片名文件夹> 下
Set-Content -LiteralPath (Join-Path $mvInbox "Space Dandy 2014.mkv") -Value "x" -Encoding Ascii
function Search-Tmdb($Kind, $Query, $YearHint) {
    @(@{ id=60874; zh='太空丹迪'; orig='Space Dandy'; year='2014'; kind='movie'
         poster=$null; overview='stub'; url='https://example.invalid/movie/60874'
         yearDelta=0; titleExact=$true; pop=9.8; votes=135 })
}
$res2 = @((New-IntakePlan).Rows)
A "不分类时生成 1 条电影计划" ($res2.Count -eq 1) "实际 $($res2.Count)"
if ($res2.Count -eq 1) {
    $expect = Join-Path (Join-Path $fresh "电影") "太空丹迪 Space Dandy (2014) {tmdb-60874}"
    A "电影直接落在电影库根下（无分类层）" ($res2[0].新路径.StartsWith($expect)) "$($res2[0].新路径)"
}

# ---- 清理 ----
Remove-Item -LiteralPath $sand -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item Env:\SHELFHAND_CONFIG -ErrorAction SilentlyContinue

Write-Output ""
if ($global:Fails -eq 0) { Write-Output "全部通过" } else { Write-Output "!! $($global:Fails) 条失败" }
exit $(if ($global:Fails -eq 0) { 0 } else { 1 })
