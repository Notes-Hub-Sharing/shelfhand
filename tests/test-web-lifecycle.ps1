<#
  shelfhand — 网页服务的生命周期：单实例 / 心跳 / 关页面自动退出
  Copyright (C) 2026 Notes-Hub-Sharing — GPL-3.0，详见 LICENSE

  全平台可跑，不需要 TMDB key（只打 /api/state、/api/ping、/api/bye）。

  阈值通过环境变量压缩到几秒，否则跑一遍要等近一分钟。
#>
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
. (Join-Path $repo "src/intake-core.ps1")

$global:Fails = 0
function A([string]$d, $c, [string]$x) {
    if ($c) { Write-Output "  PASS  $d" } else { Write-Output "  FAIL  $d   $x"; $global:Fails++ }
}

$shell = if ($script:PlatIsWin) { "powershell" } else { Join-Path $PSHOME "pwsh" }
$web   = Join-Path $repo "src/intake-web.ps1"
$port  = Get-Random -Minimum 18900 -Maximum 19400
$base  = "http://127.0.0.1:$port/"

# 沙箱配置，绝不碰真实配置
$sand = Join-Path ([IO.Path]::GetTempPath()) ("pmi-life-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
$root = Join-Path $sand "Media"
New-Item -ItemType Directory -Path $root -Force | Out-Null
$cfgP = Join-Path $sand "config.json"
$cfg = Get-DefaultConfig; $cfg.MediaRoot = $root
$cfg | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $cfgP -Encoding UTF8

# 压缩阈值：静默 3s 算离开、零客户端 3s 后退出、首个客户端最多等 25s
$envPairs = @{
    SHELFHAND_CONFIG            = $cfgP
    SHELFHAND_WEB_STALE_S       = "3"
    SHELFHAND_WEB_GRACE_S       = "3"
    SHELFHAND_WEB_FIRSTWAIT_S   = "25"
}
foreach ($k in $envPairs.Keys) { Set-Item -Path "Env:\$k" -Value $envPairs[$k] }

Write-Output "端口 $port   沙箱 $sand"
Write-Output ""

function Post([string]$Path, $Obj) {
    try {
        $json = ($Obj | ConvertTo-Json -Compress)
        $wr = Invoke-WebRequest -Uri "$base$Path" -Method Post -Body $json -UseBasicParsing -TimeoutSec 5
        [System.Text.Encoding]::UTF8.GetString($wr.RawContentStream.ToArray()) | ConvertFrom-Json
    } catch { $null }
}
function GetState {
    try {
        # ${base} 而不是 "$base`api/..." —— 后者里的 `a 是响铃字符
        $wr = Invoke-WebRequest -Uri "${base}api/state" -UseBasicParsing -TimeoutSec 5
        [System.Text.Encoding]::UTF8.GetString($wr.RawContentStream.ToArray()) | ConvertFrom-Json
    } catch { $null }
}
function Start-Web([string[]]$ExtraArgs) {
    $a = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $web, "-Port", $port, "-NoBrowser") + $ExtraArgs
    # -WindowStyle 在 Linux/macOS 版 PowerShell 上不支持，直接抛参数错误。
    # 按平台拼参数，别无条件传。
    $sp = @{ FilePath = $shell; ArgumentList = $a; PassThru = $true }
    if ($script:PlatIsWin) { $sp.WindowStyle = 'Hidden' }
    Start-Process @sp
}
function Wait-Up([int]$Seconds = 20) {
    for ($i = 0; $i -lt ($Seconds * 4); $i++) {
        if (GetState) { return $true }
        Start-Sleep -Milliseconds 250
    }
    $false
}
function Wait-Gone($Proc, [int]$Seconds) {
    for ($i = 0; $i -lt ($Seconds * 4); $i++) {
        if ($Proc.HasExited) { return $true }
        Start-Sleep -Milliseconds 250
    }
    $false
}

# ============================================================
Write-Output "===== 起服务 + 单实例 ====="
$p1 = Start-Web @()
A "服务起来了" (Wait-Up 20) "起不来：$base"
$st = GetState
A "/api/state 报的是本程序" ($st -and $st.app -eq 'shelfhand') "app=$($st.app)"

# 第二个实例应该「发现已有实例 → 退出 0」，而不是报端口占用
$p2 = Start-Web @()
A "第二个实例自己退出了（不报端口占用）" (Wait-Gone $p2 20) "第二个实例还在跑"
if ($p2.HasExited) { A "第二个实例退出码为 0（识别出是自家实例）" ($p2.ExitCode -eq 0) "退出码 $($p2.ExitCode)" }
A "第一个实例没受影响，仍在服务" ([bool](GetState)) ""

# ============================================================
Write-Output ""
Write-Output "===== 心跳能续命 ====="
$cid = "test-client-1"
$pong = Post "api/ping" @{ id = $cid }
A "/api/ping 返回 ok" ($pong -and $pong.ok) ""
A "/api/ping 回报心跳间隔" ($pong.heartbeatMs -gt 0) "heartbeatMs=$($pong.heartbeatMs)"

# 阈值是「静默 3s 算离开、零客户端再 3s 退出」= 最短 6s 就会走。
# 这里持续心跳 10 秒，必须一直活着。
$alive = $true
for ($i = 0; $i -lt 10; $i++) {
    Start-Sleep -Seconds 1
    [void](Post "api/ping" @{ id = $cid })
    if ($p1.HasExited) { $alive = $false; break }
}
A "持续心跳 10 秒（远超 6 秒阈值）服务不退出" $alive "服务在心跳期间退出了"

# ============================================================
Write-Output ""
Write-Output "===== F5 刷新不能导致退出 ====="
# 模拟刷新：旧 id 发 bye，紧接着新 id 报到 —— 这是宽限期存在的理由
[void](Post "api/bye" @{ id = $cid })
Start-Sleep -Milliseconds 700
$cid2 = "test-client-2"
[void](Post "api/ping" @{ id = $cid2 })
$alive2 = $true
for ($i = 0; $i -lt 8; $i++) {
    Start-Sleep -Seconds 1
    [void](Post "api/ping" @{ id = $cid2 })
    if ($p1.HasExited) { $alive2 = $false; break }
}
A "bye 之后马上有新页面接上，服务不退出" $alive2 "被误杀了"

# ============================================================
Write-Output ""
Write-Output "===== 关页面 → 自动退出 ====="
[void](Post "api/bye" @{ id = $cid2 })
# 阈值 3+3 秒，给到 25 秒余量
A "发了 bye 且不再心跳后，服务自动退出" (Wait-Gone $p1 25) "服务没退出（PID $($p1.Id)）"
Start-Sleep -Milliseconds 500
A "端口已释放" ($null -eq (GetState)) "端口还在响应"

# ============================================================
Write-Output ""
Write-Output "===== -Persist 下关页面不退出 ====="
$p3 = Start-Web @("-Persist")
A "常驻实例起来了" (Wait-Up 20) ""
$cid3 = "test-client-3"
[void](Post "api/ping" @{ id = $cid3 })
[void](Post "api/bye" @{ id = $cid3 })
Start-Sleep -Seconds 10          # 远超 3+3 秒阈值
A "-Persist 下关页面后仍在服务" (-not $p3.HasExited -and [bool](GetState)) "常驻实例退出了"
$sd = Post "api/shutdown" @{}
A "/api/shutdown 仍能停掉常驻实例" (Wait-Gone $p3 15) "shutdown 没生效（返回 $($sd | ConvertTo-Json -Compress)）"

# ============================================================
Write-Output ""
Write-Output "===== 长时间扫描期间不能被误杀 ====="
<#
  这是本文件里最要紧的一条。

  扫描期间主循环卡在 handler 里，完全不检查退出条件，心跳则堆在 accept 队列。
  如果退出判断放在 accept **之前**，扫完第一件事就是「距上次心跳已超时」→
  把自己杀掉，而那些心跳其实就在队列里没被读。
  正确顺序是「队列里没有待处理连接时才判退出」，本节验证这一点。

  用 StabilitySampleMs 把扫描真正拖长：Test-FileReady 每个文件 Start-Sleep 一次。
#>
$slowCfg = Join-Path $sand "config-slow.json"
$c3 = Get-DefaultConfig; $c3.MediaRoot = $root; $c3.StabilitySampleMs = 4000
$c3 | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $slowCfg -Encoding UTF8
$env:SHELFHAND_CONFIG = $slowCfg
$env:SHELFHAND_WEB_FIRSTWAIT_S = "120"
# 3 个电影文件 → 扫描里至少 12 秒纯 Start-Sleep，远超 3+3 秒的退出阈值
$mvDir = Join-Path (Join-Path $root "_入库") (Join-Path "电影" "欧美电影")
New-Item -ItemType Directory -Path $mvDir -Force | Out-Null
foreach ($n in 1, 2, 3) { Set-Content -LiteralPath (Join-Path $mvDir "Slow Movie $n (2020).mkv") -Value ("x" * $n) -Encoding Ascii }

$port = Get-Random -Minimum 19400 -Maximum 19800
$base = "http://127.0.0.1:$port/"
$p5 = Start-Web @()
A "慢扫描实例起来了" (Wait-Up 20) ""

# 裸 socket 写请求、不读响应 —— 否则客户端会一起被阻塞，没法在扫描期间发心跳
function Send-RawPost([string]$Path, [string]$Json) {
    $c = New-Object System.Net.Sockets.TcpClient
    $c.Connect("127.0.0.1", $port)
    $s = $c.GetStream()
    $b = [System.Text.Encoding]::UTF8.GetBytes($Json)
    $h = "POST /$Path HTTP/1.1`r`nHost: 127.0.0.1`r`nContent-Type: application/json`r`nContent-Length: $($b.Length)`r`nConnection: close`r`n`r`n"
    $hb = [System.Text.Encoding]::ASCII.GetBytes($h)
    $s.Write($hb, 0, $hb.Length); $s.Write($b, 0, $b.Length); $s.Flush()
    $c
}

$cid5 = "test-client-5"
[void](Post "api/ping" @{ id = $cid5 })
$socks = New-Object System.Collections.ArrayList
[void]$socks.Add((Send-RawPost "api/scan" "{}"))     # 这一发会让服务端忙十几秒
Start-Sleep -Milliseconds 300
# 扫描期间持续发心跳，它们会排在 accept 队列里等扫描结束
for ($i = 0; $i -lt 14; $i++) {
    try { [void]$socks.Add((Send-RawPost "api/ping" "{""id"":""$cid5""}")) } catch { }
    Start-Sleep -Seconds 1
}
$survived = (-not $p5.HasExited)
A "扫描期间心堆在队列里，扫完不自杀" $survived "服务在长扫描后退出了 —— 退出判断的位置错了"
if ($survived) { A "长扫描后仍能正常响应" ([bool](GetState)) "" }
foreach ($sk in $socks) { try { $sk.Close() } catch { } }
if (-not $p5.HasExited) { try { $p5.Kill() } catch { } }
$env:SHELFHAND_CONFIG = $cfgP

# ============================================================
Write-Output ""
Write-Output "===== 没有任何页面连上来时也会退出 ====="
$port = Get-Random -Minimum 19800 -Maximum 19990
$base = "http://127.0.0.1:$port/"
# FIRSTWAIT 设成 4 秒，起来后完全不发心跳，应当自行退出
$env:SHELFHAND_WEB_FIRSTWAIT_S = "4"
$p4 = Start-Web @()
A "空转实例起来了" (Wait-Up 20) ""
A "无人访问时按 FirstClientWait 自行退出" (Wait-Gone $p4 25) "空转实例一直挂着（这会留下隐藏进程）"

# ---- 收尾：确保没留下进程 ----
foreach ($pp in @($p1, $p2, $p3, $p4, $p5)) {
    if ($pp -and -not $pp.HasExited) { try { $pp.Kill() } catch { } }
}
Remove-Item -LiteralPath $sand -Recurse -Force -ErrorAction SilentlyContinue
foreach ($k in @($envPairs.Keys) + @("SHELFHAND_WEB_FIRSTWAIT_S")) {
    Remove-Item -Path "Env:\$k" -ErrorAction SilentlyContinue
}

Write-Output ""
if ($global:Fails -eq 0) { Write-Output "全部通过" } else { Write-Output "!! $($global:Fails) 条失败" }
exit $(if ($global:Fails -eq 0) { 0 } else { 1 })
