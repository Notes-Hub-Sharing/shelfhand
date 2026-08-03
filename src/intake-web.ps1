<#
  shelfhand — intake-web.ps1（网页界面，全平台）

  Copyright (C) 2026 Notes-Hub-Sharing
  本程序是自由软件，依据 GNU GPL v3 或更新版本授权，不附带任何担保。详见 LICENSE。
  This program is free software under the GNU GPL v3 or later.
  It comes with ABSOLUTELY NO WARRANTY. See LICENSE.

  This program uses TMDB and the TMDB APIs but is not endorsed,
  certified, or otherwise approved by TMDB.

  ------------------------------------------------------------------
  为什么自己用 TcpListener 实现最小 HTTP，而不用 System.Net.HttpListener：
  HttpListener 在 Windows 上绑定端口需要管理员权限或预先 netsh urlacl 保留，
  普通用户直接跑会抛 Access Denied。TcpListener 绑 127.0.0.1 无此限制，
  而且 Windows / Linux / macOS 行为一致。代价是要自己解析请求行和头部，
  但这个界面只需要 GET/POST + JSON，几十行就够。

  默认只监听 127.0.0.1（回环），外部访问不到。
  NAS 上想从别的机器访问，用 -Bind 0.0.0.0 并自己确保网络可信
  —— 注意本程序没有任何认证机制。
  ------------------------------------------------------------------

  ------------------------------------------------------------------
  进程生命周期：默认「关掉网页 → 服务自己退出」。
  页面每 10 秒发一次心跳，关标签页时用 sendBeacon 发一次告别；
  服务端在没有活跃页面且过了宽限期后自动停止。
  这样双击图标启动的隐藏进程不会一直挂在后台。

  NAS / systemd 上要常驻的，加 -Persist 关掉自动退出。
  ------------------------------------------------------------------

  用法：
      pwsh ./src/intake-web.ps1                  监听 127.0.0.1:8770 并打开浏览器
      pwsh ./src/intake-web.ps1 -Port 9000
      pwsh ./src/intake-web.ps1 -Bind 0.0.0.0 -NoBrowser -Persist
#>
[CmdletBinding()]
param(
    [int]$Port = 8770,
    [string]$Bind = "127.0.0.1",
    [switch]$NoBrowser,
    # 常驻模式：关掉网页也不退出（NAS / 服务化场景用）
    [switch]$Persist
)

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here "intake-core.ps1")

try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

# 服务端状态：计划、跳过项、扫描进度
$script:Plan     = @()
$script:Skips    = @()
$script:Scanning = $false
$script:Progress = @{ stage = ""; current = 0; total = 0; message = "" }

$script:WebRoot = Join-Path (Split-Path -Parent $here) "web"

# ---- 关页面自动退出用的状态 ----
# 每个打开的页面注册一个随机 id，心跳刷新时间戳，关闭时 sendBeacon 注销。
$script:Clients      = @{}
$script:EverHadClient = $false
$script:NoClientSince = $null
$script:StartedAt     = [DateTime]::UtcNow
# 这几个阈值可以用环境变量覆盖，只为让自动化测试不用真等 50 秒。
# 正常使用不需要动，也没做成参数以免污染命令行。
function Get-EnvInt([string]$Name, [int]$Default) {
    $v = [Environment]::GetEnvironmentVariable($Name)
    if ($v -and ($v -match '^\d+$')) { return [int]$v }
    $Default
}
$script:HeartbeatMs     = Get-EnvInt "SHELFHAND_WEB_HEARTBEAT_MS" 10000  # 前端心跳间隔，与 app.js 里同名常量一致
$script:ClientStaleS    = Get-EnvInt "SHELFHAND_WEB_STALE_S"      35     # 静默超过这么久视为该页面已关闭（容 3 次丢包）
$script:NoClientGraceS  = Get-EnvInt "SHELFHAND_WEB_GRACE_S"      15     # 零活跃页面持续这么久才退出（F5 刷新期间不能误杀）
$script:FirstClientWaitS = Get-EnvInt "SHELFHAND_WEB_FIRSTWAIT_S" 120    # 首个页面一直没连上也退出，免得留下永久隐藏进程

# ============================ 最小 HTTP ============================
function Get-Mime([string]$Path) {
    switch ([IO.Path]::GetExtension($Path).ToLower()) {
        ".html" { "text/html; charset=utf-8" }
        ".css"  { "text/css; charset=utf-8" }
        ".js"   { "application/javascript; charset=utf-8" }
        ".json" { "application/json; charset=utf-8" }
        ".svg"  { "image/svg+xml" }
        ".png"  { "image/png" }
        ".ico"  { "image/x-icon" }
        default { "application/octet-stream" }
    }
}

function Write-HttpResponse($Stream, [int]$Status, [string]$ContentType, [byte[]]$Body, [hashtable]$Extra) {
    $reason = switch ($Status) { 200 { "OK" } 400 { "Bad Request" } 404 { "Not Found" } 500 { "Internal Server Error" } default { "OK" } }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("HTTP/1.1 $Status $reason`r`n")
    [void]$sb.Append("Content-Type: $ContentType`r`n")
    [void]$sb.Append("Content-Length: $($Body.Length)`r`n")
    [void]$sb.Append("Cache-Control: no-store`r`n")
    # 这个服务只服务本机 UI，不给任何跨站脚本机会
    [void]$sb.Append("X-Content-Type-Options: nosniff`r`n")
    if ($Extra) { foreach ($k in $Extra.Keys) { [void]$sb.Append("$k`: $($Extra[$k])`r`n") } }
    [void]$sb.Append("Connection: close`r`n`r`n")
    $head = [System.Text.Encoding]::ASCII.GetBytes($sb.ToString())
    $Stream.Write($head, 0, $head.Length)
    if ($Body.Length -gt 0) { $Stream.Write($Body, 0, $Body.Length) }
    $Stream.Flush()
}

function Write-Json($Stream, $Obj, [int]$Status = 200) {
    $json = $Obj | ConvertTo-Json -Depth 8 -Compress
    if (-not $json) { $json = "null" }
    Write-HttpResponse $Stream $Status "application/json; charset=utf-8" ([System.Text.Encoding]::UTF8.GetBytes($json))
}

function Read-HttpRequest($Stream) {
    # 逐字节读到请求头结束（\r\n\r\n），再按 Content-Length 读 body。
    # 不用 StreamReader：它会缓冲过头，把 body 吞掉。
    $headBytes = New-Object System.Collections.Generic.List[byte]
    $m = 0
    $deadline = [DateTime]::UtcNow.AddSeconds(15)
    while ($m -lt 4) {
        if ([DateTime]::UtcNow -gt $deadline) { return $null }
        $b = $Stream.ReadByte()
        if ($b -lt 0) { return $null }
        $headBytes.Add([byte]$b)
        # 状态机匹配 \r\n\r\n
        if     ($m -eq 0 -and $b -eq 13) { $m = 1 }
        elseif ($m -eq 1 -and $b -eq 10) { $m = 2 }
        elseif ($m -eq 2 -and $b -eq 13) { $m = 3 }
        elseif ($m -eq 3 -and $b -eq 10) { $m = 4 }
        elseif ($b -eq 13)               { $m = 1 }
        else                             { $m = 0 }
    }
    $headText = [System.Text.Encoding]::ASCII.GetString($headBytes.ToArray())
    $lines = $headText -split "`r`n"
    $reqLine = $lines[0] -split ' '
    if ($reqLine.Count -lt 2) { return $null }
    $len = 0
    foreach ($l in $lines) {
        if ($l -match '^(?i)Content-Length:\s*(\d+)') { $len = [int]$Matches[1] }
    }
    $body = ""
    if ($len -gt 0) {
        $buf = New-Object byte[] $len
        $got = 0
        while ($got -lt $len) {
            $n = $Stream.Read($buf, $got, $len - $got)
            if ($n -le 0) { break }
            $got += $n
        }
        $body = [System.Text.Encoding]::UTF8.GetString($buf, 0, $got)
    }
    $uri = $reqLine[1]
    $q = ""
    if ($uri.Contains('?')) { $q = $uri.Substring($uri.IndexOf('?') + 1); $uri = $uri.Substring(0, $uri.IndexOf('?')) }
    @{ Method = $reqLine[0].ToUpper(); Path = $uri; Query = $q; Body = $body }
}

# ============================ 业务处理 ============================
# 把计划行转成前端用的 DTO。空集合的处理见下方 New-PlanResponse。
function ConvertTo-PlanDto($Rows) {
    $root = Get-MediaRoot
    $i = -1
    $dto = @($Rows | ForEach-Object {
        $i++
        $rel = $_.新路径
        if ($root -and $rel.StartsWith($root)) { $rel = $rel.Substring($root.Length).TrimStart('\', '/') }
        $cands = @()
        if ($_.候选) {
            # 判内容不判长度：@($null).Count 是 1，长度判断兜不住缺失的 all，
            # 结果前端会渲染出一个字段全空的候选卡片。
            $all = @($_.候选.all)
            if (-not $all -or -not $all[0]) { $all = @($_.候选) }
            # 不在这里标「当前选定」——前端用 candId 和候选 id 比对即可，
            # 服务端再算一遍容易写错（之前就写成了 $_.id -eq $_.id 这种恒真表达式）
            $cands = @($all | ForEach-Object {
                @{ id = $_.id; zh = $_.zh; orig = $_.orig; year = $_.year; votes = $_.votes
                   poster = $_.poster; url = $_.url; overview = $_.overview }
            })
        }
        @{
            index    = $i
            selected = [bool]$_.选中
            type     = $_.类型
            source   = (Split-Path $_.源 -Leaf)
            target   = $rel
            fullTarget = $_.新路径
            conf     = $_.置信度
            note     = $_.说明
            candId   = if ($_.候选) { $_.候选.id } else { $null }
            poster   = if ($_.候选) { $_.候选.poster } else { $null }
            cands    = $cands
        }
    })
    $dto
}

<#
  构造带 plan 字段的响应。

  为什么不写成「返回数组的函数」：PowerShell 的输出管道会拆解数组，
  空数组直接变 $null，调用方再 @() 就成了 [null]；换 -NoEnumerate 又会被
  ConvertTo-Json 序列化成 {"value":[],"Count":0}，前端更没法用。
  返回 hashtable 不会被拆解，且在同一作用域内做 [object[]] 强制转换，
  空集合能稳定序列化成 []，前端才能放心 plan.forEach。
#>
function New-PlanResponse([hashtable]$Extra) {
    $dto = ConvertTo-PlanDto $script:Plan
    if ($null -eq $dto) { $dto = @() }
    $h = @{ ok = $true; plan = [object[]]@($dto) }
    if ($Extra) { foreach ($k in $Extra.Keys) { $h[$k] = $Extra[$k] } }
    $h
}

function Get-StateDto {
    $cfg = Get-IntakeConfig
    @{
        app        = $script:AppName
        version    = $script:AppVersion
        repo       = $script:AppRepo
        tmdbNotice = $script:TmdbNotice
        platform   = if ($script:PlatIsWin) { "Windows" } elseif ($script:PlatIsMac) { "macOS" } else { "Linux" }
        psVersion  = $PSVersionTable.PSVersion.ToString()
        configured = [bool](Test-IntakeConfigured)
        hasKey     = [bool](Get-TmdbKey)
        mediaRoot  = $cfg.MediaRoot
        inbox      = if ($cfg.MediaRoot) { Get-InboxDir } else { "" }
        dataDir    = Get-DataDir
        configPath = Get-ConfigPath
        noFileLock = (-not $script:PlatIsWin)
        scanning   = $script:Scanning
        progress   = $script:Progress
        planCount  = @($script:Plan).Count
        highCount  = @($script:Plan | Where-Object { $_.置信度 -eq '高' }).Count
        skips      = @($script:Skips)
    }
}

function Get-ConfigDto {
    $cfg = Get-IntakeConfig -Reload
    @{
        mediaRoot  = $cfg.MediaRoot
        anime      = $cfg.Libraries.anime
        tv         = $cfg.Libraries.tv
        movie      = $cfg.Libraries.movie
        inboxName  = $cfg.InboxName
        categories = @($cfg.MovieCategories)
        plexUrl    = $cfg.PlexBaseUrl
        plexPrefs  = $cfg.PlexPrefsPath
        hasKey     = [bool](Get-TmdbKey)
        dataDir    = Get-DataDir
        configPath = Get-ConfigPath
        isWindows  = $script:PlatIsWin
    }
}

function Invoke-Api($req) {
    $body = $null
    if ($req.Body) { try { $body = $req.Body | ConvertFrom-Json } catch { } }

    switch ($req.Path) {
        "/api/state"  { return Get-StateDto }
        "/api/config" {
            if ($req.Method -eq "POST") {
                $cfg = Get-IntakeConfig
                if ($body.mediaRoot) {
                    if (-not (Test-Path -LiteralPath $body.mediaRoot)) {
                        return @{ ok = $false; error = "目录不存在：$($body.mediaRoot)" }
                    }
                    $cfg.MediaRoot = ([string]$body.mediaRoot).TrimEnd('\', '/')
                }
                if ($body.anime)     { $cfg.Libraries.anime = [string]$body.anime }
                if ($body.tv)        { $cfg.Libraries.tv    = [string]$body.tv }
                if ($body.movie)     { $cfg.Libraries.movie = [string]$body.movie }
                if ($body.inboxName) { $cfg.InboxName       = [string]$body.inboxName }
                if ($body.plexUrl)   { $cfg.PlexBaseUrl     = [string]$body.plexUrl }
                if ($null -ne $body.PSObject.Properties['plexPrefs']) { $cfg.PlexPrefsPath = [string]$body.plexPrefs }
                if ($null -ne $body.PSObject.Properties['categories']) { $cfg.MovieCategories = @($body.categories | Where-Object { $_ }) }
                Set-IntakeConfig $cfg | Out-Null
                if ($body.tmdbKey) { Set-TmdbKey ([string]$body.tmdbKey) | Out-Null }
                Get-IntakeConfig -Reload | Out-Null
                Sync-EngineState | Out-Null
                Initialize-IntakeDirs
                return @{ ok = $true; config = (Get-ConfigDto) }
            }
            return Get-ConfigDto
        }
        "/api/scan" {
            if ($script:Scanning) { return @{ ok = $false; error = "正在扫描中" } }
            if (-not (Test-IntakeConfigured)) { return @{ ok = $false; error = "尚未配置媒体库根目录" } }
            $script:Scanning = $true
            try {
                $res = New-IntakePlan -OnProgress { param($p) $script:Progress = $p }
                $script:Plan  = @($res.Rows)
                $script:Skips = @($res.Skips)
                return (New-PlanResponse @{ state = (Get-StateDto) })
            } finally { $script:Scanning = $false; $script:Progress = @{ stage = ""; current = 0; total = 0; message = "" } }
        }
        "/api/plan" { return (New-PlanResponse $null) }
        "/api/select" {
            $idx = [int]$body.index
            if ($idx -ge 0 -and $idx -lt @($script:Plan).Count) {
                $script:Plan[$idx].选中 = [bool]$body.selected
            }
            return @{ ok = $true }
        }
        "/api/selectAll" {
            foreach ($r in $script:Plan) { $r.选中 = [bool]$body.selected }
            return (New-PlanResponse $null)
        }
        "/api/target" {
            $idx = [int]$body.index
            if ($idx -ge 0 -and $idx -lt @($script:Plan).Count -and $body.target) {
                $script:Plan[$idx].新路径 = Join-Path (Get-MediaRoot) ([string]$body.target)
            }
            return (New-PlanResponse $null)
        }
        "/api/search" {
            <#
              重新搜候选：输入既可以是 TMDB 链接/ID，也可以是任意关键词。
              只换候选列表、不改路径 —— 让用户自己挑完再调 /api/pick 确认。
              这是「候选列表只有一项」的高置信行唯一的改选途径。
            #>
            $idx = [int]$body.index
            if ($idx -lt 0 -or $idx -ge @($script:Plan).Count) { return @{ ok = $false; error = "行号无效" } }
            $row = $script:Plan[$idx]
            $res = Resolve-CandidateInput $row ([string]$body.text)
            if ($res.mode -eq 'none') { return @{ ok = $false; error = $res.error } }
            $incoming = if ($res.mode -eq 'id') { @($res.cand) } else { @($res.cands) }
            $merged = @(Merge-RowCandidates $row $incoming)
            return (New-PlanResponse @{ found = @($incoming).Count; total = $merged.Count
                                        mode = $res.mode; pickId = @($incoming)[0].id })
        }
        "/api/pick" {
            # 选定某个候选（编号或手输的 TMDB 链接/ID），套用到同一部作品的所有行
            $idx = [int]$body.index
            if ($idx -lt 0 -or $idx -ge @($script:Plan).Count) { return @{ ok = $false; error = "行号无效" } }
            $row = $script:Plan[$idx]
            if (-not $row.候选) { return @{ ok = $false; error = "这一行不需要选候选（字幕跟随主视频）" } }
            $picked = $null
            $manual = $false
            if ($body.tmdbId) {
                $res = Resolve-CandidateInput $row ([string]$body.tmdbId)
                if ($res.mode -eq 'none') { return @{ ok = $false; error = $res.error } }
                if ($res.mode -eq 'search') {
                    # 输的是关键词而不是 ID：不能直接套用，先把候选换掉让用户挑
                    $merged = @(Merge-RowCandidates $row @($res.cands))
                    return (New-PlanResponse @{ searched = $true; found = @($res.cands).Count; total = $merged.Count })
                }
                $picked = $res.cand
                $manual = $true
            } else {
                $all = @($row.候选.all)
                $picked = @($all | Where-Object { $_ -and $_.id -eq [int]$body.candId })[0]
                if (-not $picked) { return @{ ok = $false; error = "候选不存在" } }
                # 前端粘链接/ID 的流程是「先 /api/search 再 /api/pick」，
                # 靠这个标记把说明写成「手动指定」而不是「人工确认」
                $manual = [bool]$body.manual
            }
            $r = Set-PlanCandidate $script:Plan $row $picked -Manual:$manual
            if ($r.Error) { return @{ ok = $false; error = $r.Error } }
            return (New-PlanResponse @{ changed = $r.Changed; newFolder = $r.NewFolder; same = $r.Same })
        }
        "/api/execute" {
            $sel = @($script:Plan | Where-Object { $_.选中 })
            if (-not $sel.Count) { return @{ ok = $false; error = "没有勾选任何条目" } }
            $err = Test-IntakePlan $sel
            if ($err) { return @{ ok = $false; error = "校验失败，未做任何改动"; details = @($err) } }
            $res = Invoke-IntakePlan $sel
            $scan = Start-PlexScan
            $script:Plan = @()
            return @{ ok = $res.Ok; moved = $res.Moved; errors = @($res.Errors); undo = $res.Undo; plexScan = $scan }
        }
        "/api/unmatched" {
            if (-not (Get-PlexToken)) { return @{ ok = $false; error = "读不到 Plex token" } }
            $items = @(Get-PlexUnmatched)
            foreach ($it in $items) { [void](Resolve-PlexMatch $it) }
            $script:Fix = $items
            return @{ ok = $true; items = @($items | ForEach-Object {
                @{ id = $_.id; lib = $_.库; title = $_.标题; year = $_.年份; suggest = $_.建议; count = $_.候选数 }
            }) }
        }
        "/api/fixmatch" {
            if (-not $script:Fix) { return @{ ok = $false; error = "先查询未匹配条目" } }
            $ok = 0; $ng = 0
            foreach ($it in $script:Fix) { if (Set-PlexMatch $it) { $ok++ } else { $ng++ } }
            return @{ ok = $true; matched = $ok; failed = $ng }
        }
        "/api/undoList" {
            $dir = Get-DataDir
            $fs = @(Get-ChildItem -LiteralPath $dir -Filter "undo-*.ps1" -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
            return @{ ok = $true; items = @($fs | ForEach-Object { @{ name = $_.Name; time = $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm') } }) }
        }
        "/api/undoRun" {
            $f = Join-Path (Get-DataDir) ([string]$body.name)
            if (-not (Test-Path -LiteralPath $f)) { return @{ ok = $false; error = "找不到 $($body.name)" } }
            $shell = if ($script:PlatIsWin) { "powershell" } else { Join-Path $PSHOME "pwsh" }
            $out = & $shell -NoProfile -File $f 2>&1 | Out-String
            return @{ ok = $true; output = $out }
        }
        "/api/browse" {
            # 服务端目录浏览，让网页也能「点击选目录」（浏览器拿不到本机路径）
            $path = [string]$body.path
            if (-not $path) {
                $roots = if ($script:PlatIsWin) {
                    @([IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady } | ForEach-Object { $_.RootDirectory.FullName })
                } else { @("/") }
                return @{ ok = $true; path = ""; parent = $null; dirs = $roots }
            }
            if (-not (Test-Path -LiteralPath $path)) { return @{ ok = $false; error = "路径不存在" } }
            $parent = Split-Path $path -Parent
            $dirs = @()
            try {
                $dirs = @(Get-ChildItem -LiteralPath $path -Directory -ErrorAction SilentlyContinue |
                          Where-Object { -not $_.Name.StartsWith('.') } | ForEach-Object { $_.FullName })
            } catch { }
            return @{ ok = $true; path = $path; parent = $parent; dirs = $dirs }
        }
        "/api/ping" {
            # 页面还开着。顺便把过期的客户端清掉。
            $id = [string]$body.id
            if ($id) { $script:Clients[$id] = [DateTime]::UtcNow; $script:EverHadClient = $true }
            return @{ ok = $true; heartbeatMs = $script:HeartbeatMs }
        }
        "/api/bye" {
            # 页面关了（sendBeacon）。不立刻退出 —— F5 刷新也会走这里，
            # 真正的退出判断交给主循环的宽限期。
            $id = [string]$body.id
            if ($id) { [void]$script:Clients.Remove($id) }
            return @{ ok = $true }
        }
        "/api/openUrl"  { return @{ ok = [bool](Open-Url ([string]$body.url)) } }
        "/api/reveal"   { return @{ ok = [bool](Show-InFileManager ([string]$body.path)) } }
        "/api/shutdown" { $script:StopServer = $true; return @{ ok = $true } }
    }
    $null
}

# ============================ 主循环 ============================
Sync-EngineState | Out-Null
if (Test-IntakeConfigured) { Initialize-IntakeDirs }

$url = "http://$(if ($Bind -eq '0.0.0.0') { '127.0.0.1' } else { $Bind }):$Port/"

<#
  端口已被占用时，先判断占用者是不是本程序的另一个实例：
  是的话直接把浏览器指过去然后退出，于是「重复点图标」= 打开已有实例的页面，
  而不是报「端口无法监听」。以前这里是无条件 exit 1。
#>
function Test-OurInstance([string]$Probe) {
    try {
        # 注意别写成 "$Probe`api/state" —— 双引号里 `a 是响铃字符(BEL)，
        # URL 会变成 ".../<BEL>pi/state"。用 ${} 或字符串拼接。
        $wr = Invoke-WebRequest -Uri "${Probe}api/state" -UseBasicParsing -TimeoutSec 3
        $txt = [System.Text.Encoding]::UTF8.GetString($wr.RawContentStream.ToArray())
        return ($txt -like '*shelfhand*')
    } catch { return $false }
}

$addr = [System.Net.IPAddress]::Parse($Bind)
$listener = New-Object System.Net.Sockets.TcpListener($addr, $Port)
<#
  必须显式独占端口。TcpListener 默认不独占（相当于 SO_REUSEADDR），
  于是第二个实例能把同一个端口再绑上去，两个进程各自 accept，
  请求随机落到其中一个 —— 单实例判断压根走不到，心跳也会丢给错误的进程。
#>
try { $listener.ExclusiveAddressUse = $true } catch { }
try { $listener.Start() }
catch {
    if (Test-OurInstance $url) {
        Write-Host ""
        Write-Host "  已有一个实例在 $url 运行，直接打开它。" -ForegroundColor Cyan
        Write-Host ""
        if (-not $NoBrowser) { [void](Open-Url $url) }
        exit 0
    }
    <#
      启动失败必须让用户看见。

      根目录的 start-web.vbs 是**无控制台**启动的（那是它存在的意义），
      所以 Write-Host 谁也看不到 —— 用户的体验就是「双击图标，什么都没发生」。
      实测踩过：端口被一个卡住的旧实例占着，Test-OurInstance 探测不通，
      于是这里静默 exit 1，界面完全没反应。

      所以：日志一定落盘，Windows 上再弹一个对话框。
    #>
    $who = ""
    try {
        $conn = @(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue)
        foreach ($c in $conn) {
            $pr = Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue
            if ($pr) { $who += "`r`n占用者：$($pr.ProcessName) (PID $($pr.Id))" }
        }
    } catch { }
    $msg = @(
        "端口 $Port 无法监听。"
        ""
        "$($_.Exception.Message)$who"
        ""
        "常见原因是上一个实例没退干净。可以："
        "  · 结束上面那个进程后重试"
        "  · 或换个端口启动：intake-web.ps1 -Port 9000"
    ) -join "`r`n"

    Write-Host $msg -ForegroundColor Red
    try {
        $log = Join-Path (Get-DataDir) "web-startup-error.log"
        "[$([DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss'))] $msg" | Out-File -LiteralPath $log -Append -Encoding UTF8
        Write-Host "（已记入 $log）" -ForegroundColor DarkGray
    } catch { }
    if ($script:PlatIsWin) {
        # 无控制台时这是用户唯一能看到的东西
        try {
            Add-Type -AssemblyName System.Windows.Forms
            [void][System.Windows.Forms.MessageBox]::Show($msg, "$script:AppName — 启动失败", 'OK', 'Error')
        } catch { }
    }
    exit 1
}

Write-Host ""
Write-Host "  $script:AppName $script:AppVersion — 网页界面已启动" -ForegroundColor Cyan
Write-Host "  $url"
if ($Bind -ne "127.0.0.1") {
    Write-Host "  ⚠ 正在监听 $Bind —— 本程序没有任何认证，请确保网络可信" -ForegroundColor Yellow
}
if ($Persist) {
    Write-Host "  常驻模式：关掉网页也不退出。按 Ctrl+C 停止"
} else {
    Write-Host "  关掉网页后约 $($script:NoClientGraceS + $script:ClientStaleS) 秒内自动退出（要常驻加 -Persist）。按 Ctrl+C 也可停止"
}
Write-Host ""
Write-Host "  $script:TmdbNotice" -ForegroundColor DarkGray
Write-Host ""

if (-not $NoBrowser) { [void](Open-Url $url) }

<#
  该不该退出。

  只在「accept 队列里没有待处理连接」时才调用 —— 顺序很要紧：
  一次几分钟的扫描期间，循环卡在 handler 里根本不检查，扫完第一件事若是
  「距上次心跳已超时」就会把自己杀掉，而此时心跳其实正堆在 accept 队列里没被读。
  先服务完待处理连接再判断，就不会误杀。
#>
function Test-AutoExit {
    if ($Persist) { return $false }
    $now = [DateTime]::UtcNow

    # 清掉静默过久的页面（浏览器崩了/断网，没机会发 bye）
    foreach ($k in @($script:Clients.Keys)) {
        if (($now - $script:Clients[$k]).TotalSeconds -gt $script:ClientStaleS) {
            [void]$script:Clients.Remove($k)
        }
    }

    if ($script:Clients.Count -gt 0) { $script:NoClientSince = $null; return $false }

    # 还没有任何页面连上来过：给浏览器一段启动时间，超时就别赖在后台
    if (-not $script:EverHadClient) {
        if (($now - $script:StartedAt).TotalSeconds -gt $script:FirstClientWaitS) {
            Write-Host "  $($script:FirstClientWaitS) 秒内没有页面连上来，自动退出。" -ForegroundColor DarkGray
            return $true
        }
        return $false
    }

    # 曾经有页面、现在一个都没有 —— 等一个宽限期，F5 刷新会在这期间重新注册
    if (-not $script:NoClientSince) { $script:NoClientSince = $now; return $false }
    if (($now - $script:NoClientSince).TotalSeconds -gt $script:NoClientGraceS) {
        Write-Host "  网页已关闭，自动退出。" -ForegroundColor DarkGray
        return $true
    }
    $false
}

$script:StopServer = $false
try {
    while (-not $script:StopServer) {
        # 非阻塞 accept：阻塞在 AcceptTcpClient() 上的话，没有请求进来时
        # 永远走不到上面的自动退出判断。
        if (-not $listener.Pending()) {
            Start-Sleep -Milliseconds 100
            if (Test-AutoExit) { break }
            continue
        }
        $client = $listener.AcceptTcpClient()
        $stream = $client.GetStream()
        try {
            $req = Read-HttpRequest $stream
            if (-not $req) { continue }

            if ($req.Path.StartsWith("/api/")) {
                $result = Invoke-Api $req
                if ($null -eq $result) { Write-Json $stream @{ ok = $false; error = "未知接口 $($req.Path)" } 404 }
                else { Write-Json $stream $result }
            } else {
                $rel = if ($req.Path -eq "/") { "index.html" } else { $req.Path.TrimStart('/') }
                # 防目录穿越：拼完必须仍在 web 根目录下
                $full = [IO.Path]::GetFullPath((Join-Path $script:WebRoot $rel))
                $rootFull = [IO.Path]::GetFullPath($script:WebRoot)
                if (-not $full.StartsWith($rootFull) -or -not (Test-Path -LiteralPath $full -PathType Leaf)) {
                    Write-HttpResponse $stream 404 "text/plain; charset=utf-8" ([System.Text.Encoding]::UTF8.GetBytes("404 Not Found"))
                } else {
                    Write-HttpResponse $stream 200 (Get-Mime $full) ([IO.File]::ReadAllBytes($full))
                }
            }
        } catch {
            try { Write-Json $stream @{ ok = $false; error = $_.Exception.Message } 500 } catch { }
        } finally {
            try { $stream.Close(); $client.Close() } catch { }
        }
    }
} finally {
    $listener.Stop()
    Write-Host "已停止" -ForegroundColor DarkGray
}
