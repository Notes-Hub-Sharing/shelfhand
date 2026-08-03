<#
  shelfhand — 网页界面 HTTP 接口验证（全平台）
  Copyright (C) 2026 Notes-Hub-Sharing — GPL-3.0，详见 LICENSE

  起真实服务、打真实 HTTP 请求。不需要 TMDB key（不走 /api/scan 的网络部分）。
#>
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
. (Join-Path $repo "src/intake-core.ps1")

$global:Fails = 0
function A([string]$d, $c, [string]$x) {
    if ($c) { Write-Output "  PASS  $d" } else { Write-Output "  FAIL  $d   $x"; $global:Fails++ }
}

# 沙箱配置
$sand = Join-Path ([IO.Path]::GetTempPath()) ("pmi-web-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
$root = Join-Path $sand "Media"
New-Item -ItemType Directory -Path $root -Force | Out-Null
$cfgP = Join-Path $sand "config.json"
$cfg = Get-DefaultConfig; $cfg.MediaRoot = $root
$cfg | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $cfgP -Encoding UTF8

# 随机端口，避免和真实实例撞
$port = Get-Random -Minimum 18800 -Maximum 19800
$shell = if ($script:PlatIsWin) { "powershell" } else { Join-Path $PSHOME "pwsh" }
$webScript = Join-Path $repo "src/intake-web.ps1"

Write-Output "平台: $(if($script:PlatIsWin){'Windows'}else{'Linux/macOS'})  端口: $port"
Write-Output ""

$env:SHELFHAND_CONFIG = $cfgP
# -WindowStyle 在 Linux/macOS 版 PowerShell 上不支持，会直接抛参数错误
$spArgs = @{
    FilePath     = $shell
    ArgumentList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $webScript, '-Port', $port, '-NoBrowser')
    PassThru     = $true
}
if ($script:PlatIsWin) { $spArgs['WindowStyle'] = 'Hidden' }
$proc = Start-Process @spArgs

# 等服务起来
$base = "http://127.0.0.1:$port"
$up = $false
for ($i = 0; $i -lt 40; $i++) {
    Start-Sleep -Milliseconds 500
    try { $null = Invoke-RestMethod -Uri "$base/api/state" -TimeoutSec 3; $up = $true; break } catch { }
}
A "服务在随机端口上起来了（TcpListener 无需管理员）" $up "等了 20 秒仍连不上 $base"
if (-not $up) {
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force }
    Remove-Item -LiteralPath $sand -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item Env:\SHELFHAND_CONFIG -ErrorAction SilentlyContinue
    Write-Output "!! 服务未启动，后续跳过"
    exit 1
}

function Get-Api([string]$p) { Invoke-RestMethod -Uri "$base$p" -TimeoutSec 20 }
function Post-Api([string]$p, $b) {
    Invoke-RestMethod -Uri "$base$p" -Method Post -TimeoutSec 60 `
        -Body ([System.Text.Encoding]::UTF8.GetBytes(($b | ConvertTo-Json -Depth 6))) `
        -ContentType "application/json"
}

Write-Output ""
Write-Output "===== 静态资源 ====="
foreach ($f in @("/", "/app.css", "/app.js")) {
    try {
        $r = Invoke-WebRequest -Uri "$base$f" -TimeoutSec 20 -UseBasicParsing
        A "$f 返回 200" ($r.StatusCode -eq 200) "$($r.StatusCode)"
    } catch { A "$f 返回 200" $false $_.Exception.Message }
}
try {
    $r = Invoke-WebRequest -Uri "$base/index.html" -TimeoutSec 20 -UseBasicParsing
    $html = [System.Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray())
    A "首页中文未乱码" ($html.Contains("扫描投放区")) ""
    A "首页有 5 个页签" (([regex]::Matches($html, 'class="tab')).Count -ge 5) ""
} catch { A "首页可读" $false $_.Exception.Message }

Write-Output ""
Write-Output "===== 防目录穿越 ====="
foreach ($bad in @("/../src/intake-core.ps1", "/..%2fsrc%2fintake-core.ps1")) {
    try {
        $r = Invoke-WebRequest -Uri "$base$bad" -TimeoutSec 10 -UseBasicParsing -ErrorAction Stop
        $txt = [System.Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray())
        A "$bad 不能读到源码" (-not $txt.Contains("Get-TmdbKey")) "竟然读到了内容"
    } catch { A "$bad 被拒绝（4xx）" $true "" }
}

Write-Output ""
Write-Output "===== /api/state ====="
$st = Get-Api "/api/state"
A "app 名正确" ($st.app -eq "shelfhand") "$($st.app)"
A "报告了平台" ([bool]$st.platform) "$($st.platform)"
A "mediaRoot 来自沙箱配置" ($st.mediaRoot -eq $root) "$($st.mediaRoot)"
A "configured 为真" ($st.configured -eq $true) "$($st.configured)"
A "含 TMDB 署名（合规）" ($st.tmdbNotice -like "*is not endorsed, certified, or otherwise approved by TMDB*") "$($st.tmdbNotice)"
A "noFileLock 与平台一致" ($st.noFileLock -eq (-not $script:PlatIsWin)) "$($st.noFileLock)"

Write-Output ""
Write-Output "===== /api/config 读写 ====="
$c = Get-Api "/api/config"
A "读到库名默认值" ($c.anime -eq "动画" -and $c.tv -eq "剧" -and $c.movie -eq "电影") "$($c.anime)/$($c.tv)/$($c.movie)"
A "分类是数组" ($c.categories.Count -eq 5) "$($c.categories.Count)"
$w = Post-Api "/api/config" @{ mediaRoot = $root; anime = "Anime"; tv = "TV"; movie = "Movies"; inboxName = "_inbox"; categories = @("A", "B"); plexUrl = "http://127.0.0.1:32400" }
A "POST 保存成功" ($w.ok -eq $true) "$($w.error)"
A "保存后库名生效" ($w.config.anime -eq "Anime") "$($w.config.anime)"
A "保存后分类生效" ($w.config.categories.Count -eq 2) "$($w.config.categories.Count)"
A "按新配置建了投放区" (Test-Path -LiteralPath (Join-Path $root "_inbox/Anime")) ""
# 改回来
$null = Post-Api "/api/config" @{ mediaRoot = $root; anime = "动画"; tv = "剧"; movie = "电影"; inboxName = "_入库"; categories = @("动画电影", "国语电影", "日本电影", "欧美电影", "香港电影") }

Write-Output ""
Write-Output "===== /api/browse（网页端点击选目录）====="
$b = Post-Api "/api/browse" @{ path = "" }
A "无参数时列出根/盘符" ($b.ok -and $b.dirs.Count -gt 0) "$($b.dirs -join ',')"
$b2 = Post-Api "/api/browse" @{ path = $sand }
A "能列出沙箱下的子目录" ($b2.ok -and (@($b2.dirs) -contains $root)) "$($b2.dirs -join ',')"
A "返回父目录用于「上一级」" ([bool]$b2.parent) "$($b2.parent)"
$b3 = Post-Api "/api/browse" @{ path = (Join-Path $sand "不存在的目录") }
A "不存在的路径返回 ok=false" ($b3.ok -eq $false) ""

Write-Output ""
Write-Output "===== /api/plan 空计划 ====="
$p = Get-Api "/api/plan"
A "空计划返回 ok" ($p.ok -eq $true) ""
A "plan 是空集合" (@($p.plan).Count -eq 0) "$(@($p.plan).Count)"

Write-Output ""
Write-Output "===== /api/execute 空勾选应被拒 ====="
$x = Post-Api "/api/execute" @{}
A "没勾选时返回 ok=false 且不动文件" ($x.ok -eq $false -and $x.error -like "*没有勾选*") "$($x.error)"

Write-Output ""
Write-Output "===== /api/undoList ====="
$u = Get-Api "/api/undoList"
A "撤销列表接口可用" ($u.ok -eq $true) ""

Write-Output ""
Write-Output "===== 未知接口 ====="
try {
    $null = Get-Api "/api/nope"
    A "未知接口返回 404" $false "竟然成功了"
} catch { A "未知接口返回 404" ($_.Exception.Response.StatusCode.value__ -eq 404) "$($_.Exception.Message)" }

# 关服务
try { $null = Post-Api "/api/shutdown" @{} } catch { }
Start-Sleep -Milliseconds 800
if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
Remove-Item -LiteralPath $sand -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item Env:\SHELFHAND_CONFIG -ErrorAction SilentlyContinue

Write-Output ""
if ($global:Fails -eq 0) { Write-Output "全部通过" } else { Write-Output "!! $($global:Fails) 条失败" }
exit $(if ($global:Fails -eq 0) { 0 } else { 1 })
