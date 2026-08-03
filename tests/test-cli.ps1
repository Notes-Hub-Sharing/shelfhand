<#
  shelfhand — CLI 非交互路径验证（全平台）
  Copyright (C) 2026 Notes-Hub-Sharing — GPL-3.0，详见 LICENSE

  只验证非交互参数路径（-About / -Scan / -Execute）。
  交互菜单需要 stdin，不在自动化测试范围内。
#>
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
. (Join-Path $repo "src/intake-core.ps1")

$global:Fails = 0
function A([string]$d, $c, [string]$x) {
    if ($c) { Write-Output "  PASS  $d" } else { Write-Output "  FAIL  $d   $x"; $global:Fails++ }
}

# 用 $PSHOME 定位当前解释器，不依赖 PATH 上有 pwsh
# （Linux 上 pwsh 常装在 ~/.local 之类不在 PATH 的地方）
$shell = if ($script:PlatIsWin) { "powershell" } else { Join-Path $PSHOME "pwsh" }
$cli   = Join-Path $repo "src/intake-cli.ps1"

# 沙箱配置 + 打桩用的假 core（CLI 会 dot-source 真 core，所以这里靠 {tmdb-} 提示走
# Get-TmdbById 之外的路径不可用；改用「文件夹名里写死 ID」也需要网络。
# 因此这里只验证不依赖网络的部分：-About、未配置时的提示、-Scan 在空投放区的表现。
$sand = Join-Path ([IO.Path]::GetTempPath()) ("pmi-cli-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
$root = Join-Path $sand "Media"
New-Item -ItemType Directory -Path $root -Force | Out-Null
$cfgP = Join-Path $sand "config.json"
$cfg = Get-DefaultConfig; $cfg.MediaRoot = $root; $cfg.StabilitySampleMs = 50
$cfg | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $cfgP -Encoding UTF8
$env:SHELFHAND_CONFIG = $cfgP

Write-Output "平台: $(if($script:PlatIsWin){'Windows'}else{'Linux/macOS'})  shell=$shell"
Write-Output ""

Write-Output "===== -About（TMDB 署名是合规硬要求）====="
$out = & $shell -NoProfile -File $cli -About 2>&1 | Out-String
A "输出含 TMDB 署名原文" ($out.Contains("is not endorsed, certified, or otherwise approved by TMDB")) ""
A "输出含 GPL 声明" ($out.Contains("GNU GPL")) ""
A "输出含无担保声明" ($out.Contains("ABSOLUTELY NO WARRANTY")) ""
A "中文未乱码" ($out.Contains("影视元数据来自")) ""

Write-Output ""
Write-Output "===== -Scan（空投放区）====="
$out = & $shell -NoProfile -File $cli -Scan 2>&1 | Out-String
A "能正常跑完不报错" ($out -notmatch 'Exception|错误记录|CategoryInfo') "$($out.Substring(0, [Math]::Min(200, $out.Length)))"
A "报告 0 条" ($out -match '共 0 条') "$($out.Trim())"
A "投放区已按配置建好" (Test-Path -LiteralPath (Join-Path $root "_入库"))
A "投放区含三个库目录" (
    (Test-Path -LiteralPath (Join-Path $root "_入库/动画")) -and
    (Test-Path -LiteralPath (Join-Path $root "_入库/剧")) -and
    (Test-Path -LiteralPath (Join-Path $root "_入库/电影"))
)

Write-Output ""
Write-Output "===== 未配置媒体库时的提示 ====="
$cfgBad = Join-Path $sand "config-empty.json"
$c2 = Get-DefaultConfig; $c2.MediaRoot = ""
$c2 | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $cfgBad -Encoding UTF8
$env:SHELFHAND_CONFIG = $cfgBad
$out = & $shell -NoProfile -File $cli -Scan 2>&1 | Out-String
A "未配置时给出明确提示而非崩溃" ($out -match '尚未配置媒体库根目录') "$($out.Trim())"
$env:SHELFHAND_CONFIG = $cfgP

Write-Output ""
Write-Output "===== Resolve-TmdbInput（CLI 粘链接靠它）====="
foreach ($case in @(
    @{ i = 'https://www.themoviedb.org/movie/1339713-obsession?language=en-US'; k = 'movie'; d = '1339713' },
    @{ i = 'https://www.themoviedb.org/tv/117465'; k = 'tv'; d = '117465' },
    @{ i = 'tmdb-1339713'; k = 'movie'; d = '1339713' },
    @{ i = '117465'; k = 'tv'; d = '117465' }
)) {
    $defKind = if ($case.k -eq 'tv') { 'tv' } else { 'movie' }
    $r = Resolve-TmdbInput $case.i $defKind
    A "解析「$($case.i)」" ($r -and $r.kind -eq $case.k -and $r.id -eq $case.d) "得到 $(if($r){"$($r.kind)/$($r.id)"}else{'null'})"
}
A "无效输入返回 null" ($null -eq (Resolve-TmdbInput "瞎写的" "movie")) ""

Remove-Item -LiteralPath $sand -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item Env:\SHELFHAND_CONFIG -ErrorAction SilentlyContinue

Write-Output ""
if ($global:Fails -eq 0) { Write-Output "全部通过" } else { Write-Output "!! $($global:Fails) 条失败" }
exit $(if ($global:Fails -eq 0) { 0 } else { 1 })
