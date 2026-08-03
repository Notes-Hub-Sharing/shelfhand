<#
  shelfhand — 扫描漏检 / 候选缺失 / 外部 ID 桥接
  Copyright (C) 2026 Notes-Hub-Sharing — GPL-3.0，详见 LICENSE

  全平台可跑，TMDB 打桩，不需要 API key。

  这一组测试对应三个真实踩过的坑：
    1. 剧集分支只枚举目录，平铺文件被静默吞掉（界面只报「没有新内容」）
    2. @($null).Count 是 1 不是 0，导致各前端的候选兜底是死代码
    3. 库里 {tvdb-xxx} 命名的目录认不出来，会在旁边再建一个目录
#>
$ErrorActionPreference = "Stop"
$core = Join-Path (Split-Path -Parent $PSScriptRoot) "src/intake-core.ps1"
. $core

$global:Fails = 0
function A([string]$desc, $cond, [string]$extra) {
    if ($cond) { Write-Output "  PASS  $desc" } else { Write-Output "  FAIL  $desc   $extra"; $global:Fails++ }
}

$sand = Join-Path ([IO.Path]::GetTempPath()) ("pmi-gaps-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
$fakeRoot = Join-Path $sand "FakeMedia"
$fakeCfg  = Join-Path $sand "config.json"
$sep = [IO.Path]::DirectorySeparatorChar

Write-Output "沙箱: $sand"
Write-Output ""

# ============================================================
Write-Output "===== PowerShell 前提：@(`$null).Count 是 1 =====",""
<#
  这不是在测 PowerShell，是把「为什么不能写 if (@($x.all).Count -eq 0)」
  钉成一条断言。五个前端都曾照这个写法写兜底，全是死代码。
#>
$noSuchKey = @{ id = 1 }
A "@(`$null).Count 等于 1（所以长度判断兜不住）" (@($noSuchKey.all).Count -eq 1) "实际 $(@($noSuchKey.all).Count)"
A "@(`$null)[0] 是 `$null（要判内容而不是长度）" ($null -eq @($noSuchKey.all)[0]) ""

# ============================================================
Write-Output ""
Write-Output "===== Get-SearchTitle -FromFileName 剥集号 ====="
$titleCases = @(
    @{ n = "[LoliHouse] The Ghost in the Shell - 04 [WebRip 1080p HEVC-10bit AAC SRTx2]"; want = "The Ghost in the Shell" }
    @{ n = "Some Show - 12v2";  want = "Some Show" }
    @{ n = "Some Show 04";      want = "Some Show" }
    @{ n = "Some Show [04]";    want = "Some Show" }
    @{ n = "Some Show E04";     want = "Some Show" }
    @{ n = "Some Show EP04";    want = "Some Show" }
    @{ n = "某剧 第04话";        want = "某剧" }
    # 名字本身带数字的剧：截掉「- 01」之后绝不能再把「00」当集号截掉
    @{ n = "[Sakurato] Gundam 00 - 01 [AVC-8bit 1080p AAC]"; want = "Gundam 00" }
)
foreach ($tc in $titleCases) {
    $got = Get-SearchTitle $tc.n -FromFileName
    A "「$($tc.n)」→「$($tc.want)」" ($got -eq $tc.want) "实际「$got」"
}
# 文件夹名不该被剥（文件夹名里的数字往往是名字的一部分）
A "文件夹名不加 -FromFileName 时保留原样" ((Get-SearchTitle "Gundam 00") -eq "Gundam 00") "实际「$(Get-SearchTitle 'Gundam 00')」"

# ============================================================
Write-Output ""
Write-Output "===== New-CandFromTmdb：all 一律至少含自己 ====="
$one = @{ id = 255358; zh = '攻壳机动队'; orig = '攻殻機動隊'; year = '2026'; kind = 'tv'
          poster = $null; overview = 'ov'; url = 'https://example.invalid/tv/255358'; votes = 30; pop = 27.5 }
$c1 = New-CandFromTmdb $one
A "不传候选列表时 all 有 1 项" (@($c1.all).Count -eq 1) "实际 $(@($c1.all).Count)"
A "不传候选列表时 all[0] 非空" ($null -ne @($c1.all)[0]) ""
A "all[0] 就是自己" (@($c1.all)[0].id -eq 255358) ""
A "保留 kind/overview/url（GUI 的套用路径曾丢这三个）" ($c1.kind -eq 'tv' -and $c1.overview -eq 'ov' -and $c1.url) ""
A "保留 votes（界面要显示「N 票」）" ($c1.votes -eq 30) "实际 $($c1.votes)"
$c2 = New-CandFromTmdb $one @($one, @{ id = 1095 })
A "传了候选列表就用它" (@($c2.all).Count -eq 2) "实际 $(@($c2.all).Count)"
$c3 = New-CandFromTmdb $one @()
A "传空列表也退回自己" (@($c3.all).Count -eq 1 -and $null -ne @($c3.all)[0]) ""
A "传 `$null 返回 `$null" ($null -eq (New-CandFromTmdb $null)) ""

# ============================================================
Write-Output ""
Write-Output "===== 外部 ID 桥接 + 缓存 ====="
$script:FindCalls = 0
function Invoke-Tmdb($Path, $Params) {
    if ($Path -eq "/find/450475" -and $Params.external_source -eq "tvdb_id") {
        $script:FindCalls++
        return @{ tv_results = @(@{ id = 255358; name = '攻壳机动队' }); movie_results = @() }
    }
    if ($Path -eq "/find/999999") { $script:FindCalls++; return @{ tv_results = @(); movie_results = @() } }
    $null
}
$script:ExternalIdCache = @{}
A "tvdb-450475 桥接到 tmdb-255358" ((Get-TmdbIdFromExternal "tvdb" "450475" "tv") -eq 255358) ""
$before = $script:FindCalls
[void](Get-TmdbIdFromExternal "tvdb" "450475" "tv")
A "第二次命中缓存，不再发请求" ($script:FindCalls -eq $before) "又发了 $($script:FindCalls - $before) 次"
A "桥接不到时返回 `$null" ($null -eq (Get-TmdbIdFromExternal "tvdb" "999999" "tv")) ""
$before2 = $script:FindCalls
[void](Get-TmdbIdFromExternal "tvdb" "999999" "tv")
A "负结果也缓存" ($script:FindCalls -eq $before2) ""

# ============================================================
Write-Output ""
Write-Output "===== Resolve-ExistingFolder 认 tvdb 目录 ====="
$libDir = Join-Path $sand "lib"
New-Item -ItemType Directory -Path (Join-Path $libDir "攻壳机动队 THE GHOST IN THE SHELL (2026) {tvdb-450475}") -Force | Out-Null
$candTv = @{ id = 255358; zh = '攻壳机动队'; orig = '攻殻機動隊'; year = '2026'; kind = 'tv' }
$resolved = Resolve-ExistingFolder $libDir $candTv "新建的目录名"
A "桥接后沿用库里已有的 tvdb 目录" ($resolved -eq "攻壳机动队 THE GHOST IN THE SHELL (2026) {tvdb-450475}") "实际「$resolved」"

# 有 tmdb 目录时必须零额外请求 —— 桥接只能是兜底，不能拖慢正常路径
$libDir2 = Join-Path $sand "lib2"
New-Item -ItemType Directory -Path (Join-Path $libDir2 "地狱乐 (2023) {tmdb-117465}") -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $libDir2 "别的剧 (2020) {tvdb-450475}") -Force | Out-Null
$callsBefore = $script:FindCalls
$r2 = Resolve-ExistingFolder $libDir2 @{ id = 117465; kind = 'tv' } "fallback"
A "tmdb 后缀直接命中" ($r2 -eq "地狱乐 (2023) {tmdb-117465}") "实际「$r2」"
A "命中 tmdb 时不发桥接请求" ($script:FindCalls -eq $callsBefore) "多发了 $($script:FindCalls - $callsBefore) 次"

# 桥接结果不匹配时不能误认
$r3 = Resolve-ExistingFolder $libDir2 @{ id = 88888; kind = 'tv' } "fallback"
A "桥接到别的 ID 时不误认" ($r3 -eq "fallback") "实际「$r3」"

# ============================================================
Write-Output ""
Write-Output "===== 平铺文件入库 + 兜底核对 ====="
foreach ($d in @("动画", "剧", "电影")) { New-Item -ItemType Directory -Path (Join-Path $fakeRoot $d) -Force | Out-Null }
$cfg = Get-DefaultConfig
$cfg.MediaRoot = $fakeRoot
$cfg.StabilitySampleMs = 50
$cfg | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $fakeCfg -Encoding UTF8
$env:SHELFHAND_CONFIG = $fakeCfg
Get-IntakeConfig -Reload | Out-Null
Sync-EngineState | Out-Null
Initialize-IntakeDirs

$script:SearchCalls = 0
function Search-Tmdb($Kind, $Query, $YearHint) {
    $script:SearchCalls++
    if ($Kind -eq 'tv' -and $Query -eq 'The Ghost in the Shell') {
        return @(@{ id=255358; zh='攻壳机动队'; orig='攻殻機動隊 THE GHOST IN THE SHELL'; year='2026'; kind='tv'
                    poster=$null; overview='stub'; url='https://example.invalid/tv/255358'
                    yearDelta=$null; titleExact=$false; pop=27.5; votes=30 },
                 @(@{ id=1095; zh='攻壳机动队 SAC'; orig='SAC'; year='2002'; kind='tv'
                      poster=$null; overview='stub2'; url='https://example.invalid/tv/1095'
                      yearDelta=$null; titleExact=$false; pop=12.4; votes=432 }))
    }
    if ($Kind -eq 'tv' -and $Query -eq 'Another Show') {
        return @(@{ id=777; zh='另一部'; orig='Another Show'; year='2021'; kind='tv'
                    poster=$null; overview='stub'; url='https://example.invalid/tv/777'
                    yearDelta=$null; titleExact=$true; pop=5.0; votes=10 })
    }
    @()
}
function Get-TmdbById($Kind, $Id) { $null }
function Get-TmdbSeasonMap($Id) { @{ 1 = 10 } }

$animeInbox = Join-Path (Get-InboxDir) "动画"
# 同一部剧的 3 个平铺文件 + 另一部剧的 1 个
foreach ($n in 4, 5, 6) {
    Set-Content -LiteralPath (Join-Path $animeInbox ("[LoliHouse] The Ghost in the Shell - {0:00} [WebRip 1080p HEVC-10bit AAC].mkv" -f $n)) -Value ("x" * $n) -Encoding Ascii
}
Set-Content -LiteralPath (Join-Path $animeInbox "Another Show - 02.mkv") -Value "xx" -Encoding Ascii
# 故意放在投放区顶层（不在任何库目录下）—— 必须被兜底核对报出来
Set-Content -LiteralPath (Join-Path (Get-InboxDir) "无处安放.mkv") -Value "xx" -Encoding Ascii
# 故意放在一个不是库目录的顶层目录下
New-Item -ItemType Directory -Path (Join-Path (Get-InboxDir) "随手建的目录") -Force | Out-Null
Set-Content -LiteralPath (Join-Path (Join-Path (Get-InboxDir) "随手建的目录") "另一个孤儿.mkv") -Value "xx" -Encoding Ascii

$res = New-IntakePlan
$rows = @($res.Rows)
$skips = @($res.Skips)

A "平铺文件产生了 4 条计划" ($rows.Count -eq 4) "实际 $($rows.Count)"
A "同一部剧只查一次 TMDB（3 个文件合并成 1 组）" ($script:SearchCalls -eq 2) "实际查了 $($script:SearchCalls) 次"

$ghost = @($rows | Where-Object { $_.源 -like "*Ghost*" })
A "3 个 Ghost 文件都进了计划" ($ghost.Count -eq 3) "实际 $($ghost.Count)"
$e4 = @($ghost | Where-Object { $_.源 -like "*- 04*" })[0]
A "E04 落到 Season 01" ($e4.新路径 -like "*$($sep)Season 01$($sep)*") "实际 $($e4.新路径)"
A "E04 文件名是 S01E04" ($e4.新路径 -like "*S01E04.mkv") "实际 $($e4.新路径)"
A "说明里标注了按文件名推断" ($e4.说明 -like "*按文件名推断剧名*") "实际 $($e4.说明)"
A "平铺行的候选列表非空且可改（2 个候选）" (@($e4.候选.all).Count -eq 2) "实际 $(@($e4.候选.all).Count)"
A "平铺行的 all[0] 非空" ($null -ne @($e4.候选.all)[0]) ""

Write-Output ""
Write-Output "  —— 兜底核对报出来的："
foreach ($s in @($skips | Where-Object { $_ -like "未处理*" })) { Write-Output "     $s" }
A "投放区顶层的孤儿文件被报出来" (@($skips | Where-Object { $_ -like "*无处安放.mkv*" }).Count -eq 1) "skips: $($skips -join ' | ')"
A "非库目录下的文件被报出来" (@($skips | Where-Object { $_ -like "*另一个孤儿.mkv*" }).Count -eq 1) ""
A "投放区根目录下的文件说明指出该放进库目录" (@($skips | Where-Object { $_ -like "*无处安放.mkv*" -and $_ -like "*没放进任何库目录*" }).Count -eq 1) ""
A "非库顶层目录的说明点名了那个目录" (@($skips | Where-Object { $_ -like "*不是已配置的库目录*" -and $_ -like "*随手建的目录*" }).Count -eq 1) ""
A "进了计划的文件不会被兜底重复报" (@($skips | Where-Object { $_ -like "*Ghost*" }).Count -eq 0) "skips: $($skips -join ' | ')"

# ---- 查不到 TMDB 的平铺组：整组都不该被兜底重复报 ----
Set-Content -LiteralPath (Join-Path $animeInbox "Unknown Show - 01.mkv") -Value "x" -Encoding Ascii
Set-Content -LiteralPath (Join-Path $animeInbox "Unknown Show - 02.mkv") -Value "xx" -Encoding Ascii
$res2 = New-IntakePlan
$skips2 = @($res2.Skips)
A "查不到时给出明确跳过说明" (@($skips2 | Where-Object { $_ -like "*TMDB 无结果*" -and $_ -like "*Unknown Show*" }).Count -eq 1) "skips: $($skips2 -join ' | ')"
A "同组第二个文件不被兜底误报成漏检" (@($skips2 | Where-Object { $_ -like "未处理*" -and $_ -like "*Unknown Show - 02*" }).Count -eq 0) "skips: $($skips2 -join ' | ')"

# ---- 平铺文件带 SxxExx 时按文件名取季号 ----
Remove-Item -LiteralPath (Join-Path $animeInbox "Unknown Show - 01.mkv"), (Join-Path $animeInbox "Unknown Show - 02.mkv") -Force
Set-Content -LiteralPath (Join-Path $animeInbox "Another Show - S02E03.mkv") -Value "xxx" -Encoding Ascii
$res3 = New-IntakePlan
$s2 = @(@($res3.Rows) | Where-Object { $_.源 -like "*S02E03*" })[0]
A "平铺文件里的 S02E03 落到 Season 02" ($s2 -and $s2.新路径 -like "*$($sep)Season 02$($sep)*") "实际 $(if($s2){$s2.新路径}else{'没这一行'})"

# ============================================================
Write-Output ""
Write-Output "===== 改选候选：Set-PlanCandidate / Resolve-CandidateInput ====="
<#
  「高置信也允许用户自己更改」的落点。重点覆盖两条：
    - $Picked 为 $null 时绝不能动路径（以前会生成「 () {tmdb-}」这种目录名）
    - 输入是关键词而不是 ID 时要能重搜（唯一候选 / ID 提示行只能靠这个改）
#>
function Get-TmdbById($Kind, $Id) {
    if ("$Id" -eq "1095") {
        return @{ id=1095; zh='攻壳机动队 SAC'; orig='SAC'; year='2002'; kind='tv'
                  poster='p2'; overview='ov2'; url='https://example.invalid/tv/1095'; votes=432; pop=12.4 }
    }
    $null
}

$candA = New-CandFromTmdb @{ id=255358; zh='攻壳机动队'; orig='攻殻機動隊'; year='2026'; kind='tv'
                             poster='p1'; overview='ov1'; url='https://example.invalid/tv/255358'; votes=30; pop=27.5 }
$fake = @(
    (New-PlanRow "剧集" "C:\in\a.mkv" "R\动画\$(Format-FolderName $candA)\Season 01\短 - S01E01.mkv" "高" "n" $candA "动画\$(Format-FolderName $candA)\Season 01")
    (New-PlanRow "字幕" "C:\in\a.ass" "R\动画\$(Format-FolderName $candA)\Season 01\短 - S01E01.ass" "高" "跟随主视频" $null "动画\$(Format-FolderName $candA)\Season 01")
)
$origPaths = @($fake | ForEach-Object { $_.新路径 })

# --- $null 候选必须是 no-op ---
$rNull = Set-PlanCandidate $fake $fake[0] $null
A "传 `$null 候选：Changed 为 0" ($rNull.Changed -eq 0) "实际 $($rNull.Changed)"
A "传 `$null 候选：给出错误说明" ([bool]$rNull.Error) ""
$unchanged = $true
for ($k = 0; $k -lt $fake.Count; $k++) { if ($fake[$k].新路径 -ne $origPaths[$k]) { $unchanged = $false } }
A "传 `$null 候选：一条路径都没动" $unchanged "路径被改了：$($fake.新路径 -join ' | ')"
A "传 `$null 候选：不会生成 () {tmdb-} 这种垃圾名" (@($fake | Where-Object { $_.新路径 -like "*{tmdb-}*" }).Count -eq 0) ""

# --- 同一个候选：不改路径但算人工确认 ---
$fake[0].置信度 = "低"; $fake[0].选中 = $false
$rSame = Set-PlanCandidate $fake $fake[0] $fake[0].候选
A "选中的就是当前候选：Same 为真" ($rSame.Same) ""
A "选中的就是当前候选：路径不变" ($fake[0].新路径 -eq $origPaths[0]) "实际 $($fake[0].新路径)"
A "选中的就是当前候选：仍提为高置信" ($fake[0].置信度 -eq '高') "实际 $($fake[0].置信度)"
A "选中的就是当前候选：仍自动勾上" ($fake[0].选中 -eq $true) ""
A "字幕行也被一起处理" ($rSame.Changed -eq 2) "实际 $($rSame.Changed)"

# --- 换成别的候选：路径跟着改，字幕行也改 ---
$candB = @{ id=1095; zh='攻壳机动队 SAC'; orig='SAC'; year='2002'; kind='tv'
            poster='p2'; overview='ov2'; url='https://example.invalid/tv/1095'; votes=432; pop=12.4 }
$rDiff = Set-PlanCandidate $fake $fake[0] $candB -Manual
A "换候选：Same 为假" (-not $rDiff.Same) ""
A "换候选：两行都改了" ($rDiff.Changed -eq 2) "实际 $($rDiff.Changed)"
A "换候选：新路径含 tmdb-1095" ($fake[0].新路径 -like "*{tmdb-1095}*") "实际 $($fake[0].新路径)"
A "换候选：字幕行也跟着改" ($fake[1].新路径 -like "*{tmdb-1095}*") "实际 $($fake[1].新路径)"
A "换候选：分组也跟着改" ($fake[0].分组 -like "*{tmdb-1095}*") "实际 $($fake[0].分组)"
A "换候选：说明标注手动指定" ($fake[0].说明 -like "*手动指定*") "实际 $($fake[0].说明)"
A "换候选后候选对象仍带 kind/overview/url（GUI 那份曾丢这三个）" (
    $fake[0].候选.kind -eq 'tv' -and $fake[0].候选.overview -eq 'ov2' -and $fake[0].候选.url
) "kind=$($fake[0].候选.kind) ov=$($fake[0].候选.overview) url=$($fake[0].候选.url)"
A "换候选后海报也更新" ($fake[0].海报 -eq 'p2') "实际 $($fake[0].海报)"
A "字幕行不该被塞候选对象" ($null -eq $fake[1].候选) ""

# --- 输入解析：ID / 链接 / 关键词 ---
$rowX = $fake[0]
$byId = Resolve-CandidateInput $rowX "1095"
A "纯数字按 ID 解析" ($byId.mode -eq 'id' -and $byId.cand.id -eq 1095) "mode=$($byId.mode)"
$byUrl = Resolve-CandidateInput $rowX "https://www.themoviedb.org/tv/1095"
A "TMDB 链接按 ID 解析" ($byUrl.mode -eq 'id' -and $byUrl.cand.id -eq 1095) "mode=$($byUrl.mode)"
$byKw = Resolve-CandidateInput $rowX "The Ghost in the Shell"
A "普通文字当关键词重搜" ($byKw.mode -eq 'search' -and @($byKw.cands).Count -eq 2) "mode=$($byKw.mode) 数=$(@($byKw.cands).Count)"
$byNone = Resolve-CandidateInput $rowX "搜不到的鬼东西"
A "搜不到时给出说明而不是崩" ($byNone.mode -eq 'none' -and $byNone.error) "mode=$($byNone.mode)"
$byEmpty = Resolve-CandidateInput $rowX "   "
A "空输入给出提示" ($byEmpty.mode -eq 'none') ""
A "字幕行拒绝指定候选" ((Resolve-CandidateInput $fake[1] "1095").mode -eq 'none') ""

# --- 合并候选：新的排前面、按 id 去重 ---
$rowY = $fake[0]
$before = @($rowY.候选.all).Count
$merged = @(Merge-RowCandidates $rowY @($byKw.cands))
A "合并后候选变多" ($merged.Count -gt $before) "合并前 $before 合并后 $($merged.Count)"
A "新候选排在最前" ($merged[0].id -eq @($byKw.cands)[0].id) "实际 $($merged[0].id)"
$ids = @($merged | ForEach-Object { $_.id })
A "按 id 去重（无重复）" (($ids | Sort-Object -Unique).Count -eq $ids.Count) "$($ids -join ',')"
A "合并结果写回了行的候选列表" (@($rowY.候选.all).Count -eq $merged.Count) ""
A "合并不改变当前选定" ($rowY.候选.id -eq 1095) "实际 $($rowY.候选.id)"

# ============================================================
Remove-Item -LiteralPath $sand -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item Env:\SHELFHAND_CONFIG -ErrorAction SilentlyContinue

Write-Output ""
if ($global:Fails -eq 0) { Write-Output "全部通过" } else { Write-Output "!! $($global:Fails) 条失败" }
exit $(if ($global:Fails -eq 0) { 0 } else { 1 })
