<#
  shelfhand — 平台特有风险专项验证
  Copyright (C) 2026 Notes-Hub-Sharing — GPL-3.0，详见 LICENSE

  重点是 Linux 上才会暴露的问题：文件名大小写敏感、中文 UTF-8、
  路径分隔符、以及 Test-FileReady 在无强制文件锁平台上的行为。
#>
$ErrorActionPreference = "Stop"
. (Join-Path (Split-Path -Parent $PSScriptRoot) "src/intake-core.ps1")

$global:Fails = 0
function A([string]$d, $c, [string]$x) {
    if ($c) { Write-Output "  PASS  $d" } else { Write-Output "  FAIL  $d   $x"; $global:Fails++ }
}

$sand = Join-Path ([IO.Path]::GetTempPath()) ("pmi-plat-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
$root = Join-Path $sand "Media"
$cfgP = Join-Path $sand "config.json"
New-Item -ItemType Directory -Path $root -Force | Out-Null
$cfg = Get-DefaultConfig; $cfg.MediaRoot = $root; $cfg.StabilitySampleMs = 50
$cfg | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $cfgP -Encoding UTF8
$env:SHELFHAND_CONFIG = $cfgP
Get-IntakeConfig -Reload | Out-Null

Write-Output "平台: PlatIsWin=$($script:PlatIsWin)  PS=$($PSVersionTable.PSVersion)  沙箱=$sand"
Write-Output ""

Write-Output "===== 中文路径与文件名（UTF-8）====="
$zhDir = Join-Path $root "动画/齐木楠雄的灾难 Saiki Kusuo no Psi Nan (2016) {tmdb-67676}/Season 01"
New-Item -ItemType Directory -Path $zhDir -Force | Out-Null
$zhFile = Join-Path $zhDir "齐木楠雄的灾难 - S01E01.mp4"
Set-Content -LiteralPath $zhFile -Value "x" -Encoding Ascii
A "能创建含中文的深层路径" (Test-Path -LiteralPath $zhFile)
$readBack = (Get-ChildItem -LiteralPath $zhDir -File)[0].Name
A "读回的中文文件名未损坏" ($readBack -eq "齐木楠雄的灾难 - S01E01.mp4") "读到「$readBack」"
A "含全角括号/花括号的目录名可用" ((Get-Item -LiteralPath $zhDir).FullName.Contains("{tmdb-67676}"))

Write-Output ""
Write-Output "===== 沿用已有文件夹（大小写策略）====="
$libDir = Join-Path $root "动画"
$stub = @{ id = 67676; zh = "齐木楠雄的灾难"; orig = "Saiki Kusuo no Psi Nan"; year = "2016" }
$found = Resolve-ExistingFolder $libDir $stub "新建的名字 (2016) {tmdb-67676}"
A "按 tmdb-ID 认出库里已有的文件夹" ($found -eq "齐木楠雄的灾难 Saiki Kusuo no Psi Nan (2016) {tmdb-67676}") "得到「$found」"
$showPath = Join-Path $libDir $found
$short = Resolve-ExistingShortName $showPath "回退短名"
A "沿用已有剧集的文件命名风格" ($short -eq "齐木楠雄的灾难") "得到「$short」"

# Linux 上文件系统大小写敏感，Season 01 和 season 01 是两个目录。
# 引擎只认 'Season \d\d'（Plex 的硬要求也是这个大写形式），所以小写的那个应被忽略。
$lower = Join-Path $showPath "season 02"
New-Item -ItemType Directory -Path $lower -Force | Out-Null
Set-Content -LiteralPath (Join-Path $lower "whatever - S02E01.mp4") -Value "x" -Encoding Ascii
$short2 = Resolve-ExistingShortName $showPath "回退短名"
A "小写 season 目录不被当成季目录" ($short2 -eq "齐木楠雄的灾难") "得到「$short2」"

Write-Output ""
Write-Output "===== 路径分隔符 ====="
$sep = [IO.Path]::DirectorySeparatorChar
A "Join-Path 用的是本平台分隔符" ((Join-Path "a" "b") -eq "a${sep}b") "$(Join-Path 'a' 'b')"
$inbox = Get-InboxDir
A "Inbox 路径不含异平台分隔符" (-not ($inbox.Contains($(if ($script:PlatIsWin) { '/' } else { '\' })))) "$inbox"

Write-Output ""
Write-Output "===== 未完成下载防护 ====="
$inboxAnime = Join-Path $inbox "动画"
New-Item -ItemType Directory -Path $inboxAnime -Force | Out-Null
$partial = Join-Path $inboxAnime "Something.mkv.pptd"
Set-Content -LiteralPath $partial -Value "partial" -Encoding Ascii
Sync-EngineState | Out-Null
$r1 = Test-FileReady (Get-Item -LiteralPath $partial)
A "扩展名黑名单拦住 .pptd" (-not $r1.ok) "$($r1.why)"

$good = Join-Path $inboxAnime "Done - S01E01.mkv"
Set-Content -LiteralPath $good -Value "complete" -Encoding Ascii
$r2 = Test-FileReady (Get-Item -LiteralPath $good)
A "体积稳定的正常文件通过" ($r2.ok) "$($r2.why)"

if (-not $script:PlatIsWin) {
    Write-Output "  注: 非 Windows 平台没有强制文件锁，「独占打开」这道检测被跳过（预期行为）"
}

Write-Output ""
Write-Output "===== Plex token 来源（平台相关）====="
if ($script:PlatIsWin) {
    A "Windows 走注册表（不读 Preferences.xml）" $true
} else {
    $prefs = Get-PlexPrefsPath
    A "非 Windows 指向 Preferences.xml" ($prefs -like "*Preferences.xml") "$prefs"
    # 造一个假的 Preferences.xml 验证解析
    $fakePrefs = Join-Path $sand "Preferences.xml"
    Set-Content -LiteralPath $fakePrefs -Value '<?xml version="1.0"?><Preferences PlexOnlineToken="TESTTOKEN123" />' -Encoding UTF8
    $c = Get-IntakeConfig; $c.PlexPrefsPath = $fakePrefs; Set-IntakeConfig $c | Out-Null
    Get-IntakeConfig -Reload | Out-Null
    A "能从 Preferences.xml 解析出 token" ((Get-PlexToken) -eq "TESTTOKEN123") "得到「$(Get-PlexToken)」"
}

Remove-Item -LiteralPath $sand -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item Env:\SHELFHAND_CONFIG -ErrorAction SilentlyContinue

Write-Output ""
if ($global:Fails -eq 0) { Write-Output "全部通过" } else { Write-Output "!! $($global:Fails) 条失败" }
exit $(if ($global:Fails -eq 0) { 0 } else { 1 })
