<#
  shelfhand — intake-core.ps1（引擎，无界面 / engine, UI-agnostic）

  Copyright (C) 2026 Notes-Hub-Sharing
  本程序是自由软件：你可以依据 GNU 通用公共许可证第 3 版或（可选）任何更新版本
  重新分发和/或修改它。本程序不附带任何担保。详见随附的 LICENSE 文件。

  This program is free software: you can redistribute it and/or modify it under
  the terms of the GNU General Public License as published by the Free Software
  Foundation, either version 3 of the License, or (at your option) any later
  version. This program comes with ABSOLUTELY NO WARRANTY. See LICENSE.

  ------------------------------------------------------------------
  This program uses TMDB and the TMDB APIs but is not endorsed,
  certified, or otherwise approved by TMDB.
  ------------------------------------------------------------------

  这个文件是唯一含业务逻辑的地方；GUI / CLI / 网页 UI 都只是薄壳。
  引擎严格不依赖任何界面：不出现 Write-Host / MessageBox，
  需要报告进度时通过 -OnProgress 回调，不直接往屏幕写。

  兼容 Windows PowerShell 5.1 和 PowerShell 7+（Windows / Linux / macOS）。
  因此不能使用 7-only 语法（?? 、?. 、三元运算符）。

  命令行用法：
      . ./intake-core.ps1
      $res = New-IntakePlan
      Invoke-IntakePlan $res.Rows
#>

<#
  ============================ 身份 ============================
  名称、版本、仓库地址、TMDB 署名 —— **只在这里定义一次**。

  四个前端都 dot-source 本文件，所以它们直接用这些变量即可。
  以前是四个前端各写一遍，发版时必然漏掉一处、版本号就此漂移。
  发布打包脚本 build-release.ps1 也从这里读版本号。
#>
$script:AppName    = "shelfhand"
$script:AppVersion = "0.1.0"
$script:AppRepo    = "https://github.com/Notes-Hub-Sharing/shelfhand"
$script:TmdbNotice = "This program uses TMDB and the TMDB APIs but is not endorsed, certified, or otherwise approved by TMDB."

# ============================ 平台适配 ============================
# 5.1 里没有 $IsWindows 这个自动变量，所以用「不等于 $false」来判断：
# 5.1 下取到 $null（-ne $false 为真），PS7 下取到真正的布尔值。
#
# ⚠ 这两个变量刻意加了 Plat 前缀。不能沿用 IsWindows / IsMacOS 这两个名字 ——
#   PS7 里它们是只读自动变量，即便加 script: 作用域前缀，赋值也会直接抛
#   "Cannot overwrite variable IsMacOS because it is read-only or constant"。
#   （这是在 WSL 里实测才暴露出来的，Windows 5.1 上不会报错。）
$script:PlatIsWin = ($IsWindows -ne $false)
$script:PlatIsMac = ($IsMacOS -eq $true)

function Get-DataDir {
    <# 配置、私钥、撤销脚本的存放位置。刻意放在媒体库之外：
       媒体库保持干净，也从根上避免私钥被误提交进仓库。 #>
    if ($script:PlatIsWin) {
        $base = $env:LOCALAPPDATA
        if (-not $base) { $base = Join-Path $env:USERPROFILE "AppData\Local" }
    } else {
        $base = $env:XDG_CONFIG_HOME
        if (-not $base) { $base = Join-Path $HOME ".config" }
    }
    $dir = Join-Path $base "shelfhand"
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $dir
}

function Open-Url([string]$Url) {
    if (-not $Url) { return $false }
    try {
        if ($script:PlatIsWin)        { Start-Process $Url }
        elseif ($script:PlatIsMac)  { & open $Url }
        else                      { & xdg-open $Url }
        $true
    } catch { $false }
}

function Show-InFileManager([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    try {
        if ($script:PlatIsWin) { Start-Process explorer.exe "/select,`"$Path`"" }
        else {
            $parent = Split-Path $Path -Parent
            if ($script:PlatIsMac) { & open $parent } else { & xdg-open $parent }
        }
        $true
    } catch { $false }
}

# 260 字符限制是 Windows 的事，Linux/macOS 不适用
function Get-MaxPathLength { if ($script:PlatIsWin) { 260 } else { 4096 } }

# ============================ 配置 ============================
$script:Config = $null

function Get-DefaultConfig {
    @{
        MediaRoot            = ""
        Libraries            = @{ anime = "动画"; tv = "剧"; movie = "电影" }
        MovieCategories      = @("动画电影", "国语电影", "日本电影", "欧美电影", "香港电影")
        InboxName            = "_入库"
        TmdbLanguage         = "zh-CN"
        PlexBaseUrl          = "http://127.0.0.1:32400"
        PlexPrefsPath        = ""      # 仅 Linux/macOS 需要；留空则用默认位置
        VideoExtensions      = @(".mkv", ".mp4", ".avi", ".m4v", ".ts", ".mov", ".flv", ".webm", ".wmv", ".rmvb", ".m2ts")
        SubtitleExtensions   = @(".ass", ".ssa", ".srt", ".sup", ".vtt")
        IncompleteExtensions = @(".pptd", ".part", ".!qb", ".crdownload", ".downloading", ".tmp", ".td", ".aria2", ".!ut", ".bc!")
        # 体积稳定性采样间隔。Linux 默认更长，因为那边没有强制文件锁可用（见 Test-FileReady）
        StabilitySampleMs    = 0       # 0 = 用平台默认值
    }
}

function Get-ConfigPath {
    if ($env:SHELFHAND_CONFIG) { return $env:SHELFHAND_CONFIG }
    Join-Path (Get-DataDir) "config.json"
}

function Get-IntakeConfig([switch]$Reload) {
    if ($script:Config -and -not $Reload) { return $script:Config }
    $cfg = Get-DefaultConfig
    $p = Get-ConfigPath
    if (Test-Path -LiteralPath $p) {
        try {
            $raw = [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            # 逐字段覆盖，这样新增配置项时老的 config.json 仍然可用
            foreach ($k in @($cfg.Keys)) {
                if ($null -ne $raw.PSObject.Properties[$k]) {
                    $v = $raw.$k
                    if ($k -eq 'Libraries') {
                        foreach ($lk in @('anime', 'tv', 'movie')) {
                            if ($null -ne $v.PSObject.Properties[$lk]) { $cfg.Libraries[$lk] = [string]$v.$lk }
                        }
                    } elseif ($cfg[$k] -is [array]) {
                        $cfg[$k] = @($v)
                    } else {
                        $cfg[$k] = $v
                    }
                }
            }
        } catch { Write-Warning "配置文件解析失败，改用默认值：$($_.Exception.Message)" }
    }
    if ([int]$cfg.StabilitySampleMs -le 0) {
        # Linux 上没有强制文件锁，只能更依赖体积采样，所以间隔放长
        $cfg.StabilitySampleMs = if ($script:PlatIsWin) { 1200 } else { 3000 }
    }
    $script:Config = $cfg
    $cfg
}

function Set-IntakeConfig($Config) {
    $p = Get-ConfigPath
    $dir = Split-Path $p -Parent
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    ($Config | ConvertTo-Json -Depth 6) | Set-Content -LiteralPath $p -Encoding UTF8
    $script:Config = $Config
    $p
}

function Test-IntakeConfigured {
    $cfg = Get-IntakeConfig
    if (-not $cfg.MediaRoot) { return $false }
    Test-Path -LiteralPath $cfg.MediaRoot
}

# ---- 派生路径（原来是写死的 $script:Root / $Inbox / $Tools）----
function Get-MediaRoot { (Get-IntakeConfig).MediaRoot }
function Get-InboxDir  { $cfg = Get-IntakeConfig; Join-Path $cfg.MediaRoot $cfg.InboxName }
function Get-LibDir([string]$Key) { $cfg = Get-IntakeConfig; Join-Path $cfg.MediaRoot $cfg.Libraries[$Key] }

# 供内部使用的扩展名集合
function Get-VidExt { @((Get-IntakeConfig).VideoExtensions) }
function Get-SubExt { @((Get-IntakeConfig).SubtitleExtensions) }
function Get-BadExt { @((Get-IntakeConfig).IncompleteExtensions) }

function Initialize-IntakeDirs {
    $cfg = Get-IntakeConfig
    if (-not $cfg.MediaRoot) { return }
    $inbox = Get-InboxDir
    New-Item -ItemType Directory -Path (Get-DataDir) -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $inbox $cfg.Libraries.anime) -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $inbox $cfg.Libraries.tv)    -Force | Out-Null
    $mvInbox = Join-Path $inbox $cfg.Libraries.movie
    New-Item -ItemType Directory -Path $mvInbox -Force | Out-Null
    foreach ($c in @($cfg.MovieCategories)) {
        if ($c) { New-Item -ItemType Directory -Path (Join-Path $mvInbox $c) -Force | Out-Null }
    }
}

<#
  把配置同步到引擎内部使用的 script 变量。
  所有对外入口（New-IntakePlan / Invoke-IntakePlan / Test-* / Clear-*）开头都要调一次。
  这样做而不是让 body 里每处都调 Get-IntakeConfig：避免几百次重复读配置，
  也让原有代码的改动面最小。
#>
function Sync-EngineState {
    $cfg = Get-IntakeConfig
    $script:Root      = $cfg.MediaRoot
    $script:Inbox     = Join-Path $cfg.MediaRoot $cfg.InboxName
    $script:Tools     = Get-DataDir
    $script:VidExt    = @($cfg.VideoExtensions)
    $script:SubExt    = @($cfg.SubtitleExtensions)
    $script:BadExt    = @($cfg.IncompleteExtensions)
    $script:MovieCats = @($cfg.MovieCategories)
    $script:LibAnime  = $cfg.Libraries.anime
    $script:LibTv     = $cfg.Libraries.tv
    $script:LibMovie  = $cfg.Libraries.movie
    $script:SampleMs  = [int]$cfg.StabilitySampleMs
    $cfg
}

# ============================ 进度回调 ============================
# 前端（GUI / CLI / 网页）传一个 scriptblock 进来接收进度，引擎自己不碰屏幕。
$script:ProgressCb = $null
function Report-Progress([string]$Stage, [int]$Current, [int]$Total, [string]$Message) {
    if ($script:ProgressCb) {
        try { & $script:ProgressCb @{ stage = $Stage; current = $Current; total = $Total; message = $Message } } catch { }
    }
}

# ============================ TMDB ============================
$script:TmdbKey = $null

function Get-TmdbKeyPath { Join-Path (Get-DataDir) "tmdb.key" }

function Get-TmdbKey {
    if ($script:TmdbKey) { return $script:TmdbKey }
    $f = Get-TmdbKeyPath
    if (Test-Path -LiteralPath $f) {
        $k = ([System.IO.File]::ReadAllText($f, [System.Text.Encoding]::UTF8)).Trim()
        if ($k) { $script:TmdbKey = $k; return $k }
    }
    if ($env:TMDB_KEY) { $script:TmdbKey = $env:TMDB_KEY.Trim(); return $script:TmdbKey }
    $null
}

function Set-TmdbKey([string]$Key) {
    $f = Get-TmdbKeyPath
    [System.IO.File]::WriteAllText($f, $Key.Trim(), (New-Object System.Text.UTF8Encoding($false)))
    $script:TmdbKey = $Key.Trim()
    $f
}

function Invoke-Tmdb($Path, $Params) {
    $key = Get-TmdbKey
    if (-not $key) { return $null }
    $qs = ($Params.GetEnumerator() | ForEach-Object { "$($_.Key)=$([uri]::EscapeDataString([string]$_.Value))" }) -join '&'
    $uri = "https://api.themoviedb.org/3$Path`?$qs"
    $hdr = @{ Accept = "application/json" }
    if ($key.StartsWith("eyJ")) { $hdr["Authorization"] = "Bearer $key" } else { $uri += "&api_key=$key" }
    for ($i = 1; $i -le 3; $i++) {
        try { return Invoke-RestMethod -Uri $uri -Headers $hdr -TimeoutSec 30 }
        catch {
            if ($i -eq 3) { Write-Verbose "TMDB 失败: $($_.Exception.Message)"; return $null }
            Start-Sleep -Seconds ($i * 2)
        }
    }
}

# 标题规范化：去掉空格/标点、转小写，用于判断「是不是同一个名字」
function Get-NormTitle([string]$s) {
    if (-not $s) { return "" }
    ($s -replace '[\s\.\-_:：、·,，!！?？''"“”（）()\[\]【】/\\]', '').ToLowerInvariant()
}

<#
  返回候选数组。
  年份**只作参考，绝不作为 API 过滤条件** ——
  发布文件名里的年份经常和 TMDB 的主发行年不一致（抢先版/地区发行/流媒体日期）。
  真实翻车案例：«Obsession 2025 ...» 的正确条目是 tmdb-1339713，TMDB 发行日是 2026-05-15；
  加了 primary_release_year=2025 就把它直接排除了，还剩 8 个错的结果，
  于是「零结果才退回」的兜底也没触发，最后把排第 13 的错条目当成了首选。
  不带年份搜时，正确答案在 TMDB 相关度里排第 1。
#>
function Search-Tmdb($Kind, $Query, $YearHint) {
    if (-not $Query) { return @() }
    $p = @{ query = $Query; language = "zh-CN"; include_adult = "false" }
    $r = Invoke-Tmdb "/search/$Kind" $p
    if ((-not $r) -or ($r.results.Count -eq 0)) { return @() }
    $out = @()
    foreach ($t in @($r.results | Select-Object -First 12)) {
        if ($Kind -eq "tv") { $zh = $t.name;  $orig = $t.original_name;  $d = $t.first_air_date }
        else                { $zh = $t.title; $orig = $t.original_title; $d = $t.release_date }
        $y = if ($d -and $d.Length -ge 4) { $d.Substring(0, 4) } else { "" }
        $delta = $null
        if ($YearHint -and $y) { $delta = [Math]::Abs([int]$y - [int]$YearHint) }
        $nq = Get-NormTitle $Query
        $out += @{
            id = $t.id; zh = $zh; orig = $orig; year = $y; kind = $Kind
            overview = $t.overview
            yearDelta = $delta
            pop = [double]$t.popularity
            votes = [int]$t.vote_count
            # 中文名或原名任一与搜索词同名即算同名
            titleExact = ((Get-NormTitle $zh) -eq $nq) -or ((Get-NormTitle $orig) -eq $nq)
            url = "https://www.themoviedb.org/$Kind/$($t.id)?language=zh-CN"
            poster = if ($t.poster_path) { "https://image.tmdb.org/t/p/w342$($t.poster_path)" } else { $null }
        }
    }
    <#
      完全保持 TMDB 的相关度原序，不做任何重排。
      试过「把同名的提到前面」，结果更糟：Cowboy Bebop 的 1998 动画在 TMDB 上
      zh=星际牛仔 / orig=カウボーイビバップ，跟 "Cowboy Bebop" 都不字面相等，
      而 2021 真人版英文名正好相等，于是被顶到第一位。
      TMDB 自己的相关度（含热度权重）在实测的两个翻车案例里都是对的。
      titleExact / yearDelta 只留给置信度判定和界面显示用。
    #>
    @($out)
}

function Get-TmdbById($Kind, $Id) {
    $r = Invoke-Tmdb "/$Kind/$Id" @{ language = "zh-CN" }
    if (-not $r) { return $null }
    if ($Kind -eq "tv") { $zh = $r.name;  $orig = $r.original_name;  $d = $r.first_air_date }
    else                { $zh = $r.title; $orig = $r.original_title; $d = $r.release_date }
    # votes 必须给：界面上要显示「N 票」，缺了这个键手动指定后那一栏是空白。
    # all 一律带上（至少是自己），否则前端候选列表拿到 $null —— 见 New-CandFromTmdb。
    @{
        id = $r.id; zh = $zh; orig = $orig; kind = $Kind
        year = if ($d -and $d.Length -ge 4) { $d.Substring(0, 4) } else { "" }
        overview = $r.overview
        votes = [int]$r.vote_count
        pop = [double]$r.popularity
        url = "https://www.themoviedb.org/$Kind/$($r.id)?language=zh-CN"
        poster = if ($r.poster_path) { "https://image.tmdb.org/t/p/w342$($r.poster_path)" } else { $null }
    }
}

<#
  把 tvdb / imdb 外部 ID 桥接成 tmdb ID。

  为什么需要：库里可能存在用 `{tvdb-450475}` 命名的剧集目录（Plex 同样认这种提示），
  而本工具搜的是 TMDB，拿到的是 tmdb ID。没有桥接的话 Resolve-ExistingFolder
  按 `{tmdb-<id>}` 后缀匹配不上，给在追的番补新集会在旁边**再建一个目录**。
  实测：/find/450475?external_source=tvdb_id 精确返回 1 条 = tmdb-255358。

  结果缓存在进程内（含「查不到」的负结果），因为 Resolve-ExistingFolder
  每次扫描都可能对同一批目录反复问。
#>
$script:ExternalIdCache = @{}
function Get-TmdbIdFromExternal([string]$Source, [string]$Id, [string]$Kind) {
    if (-not $Source -or -not $Id) { return $null }
    $key = "$Source/$Id/$Kind"
    if ($script:ExternalIdCache.ContainsKey($key)) { return $script:ExternalIdCache[$key] }

    # imdb 的 ID 带 tt 前缀，tvdb 是纯数字；/find 的参数名固定是 <source>_id
    $r = Invoke-Tmdb "/find/$Id" @{ external_source = "$($Source)_id"; language = "zh-CN" }
    $hit = $null
    if ($r) {
        $lists = if ($Kind -eq "movie") { @($r.movie_results, $r.tv_results) } else { @($r.tv_results, $r.movie_results) }
        foreach ($lst in $lists) {
            $first = @($lst)[0]
            if ($first -and $first.id) { $hit = [int]$first.id; break }
        }
    }
    $script:ExternalIdCache[$key] = $hit
    $hit
}

<#
  统一构造计划行里的「候选」对象。

  `all` **一律至少包含自己**。这一条是硬要求：前端的候选列表直接读 `all`，
  拿到 $null 会渲染出一个空白候选项，用户按「套用」时 $null 会一路走到
  Format-FolderName，生成垃圾目录名。以前 ID 提示路径根本没赋 all，
  而各前端的兜底 `if (@($cand.all).Count -eq 0)` 是死代码 ——
  @($null).Count 在 PowerShell 里是 1 而不是 0，所以永远不触发。
#>
function New-CandFromTmdb($C, $All) {
    if (-not $C) { return $null }
    $list = @($All)
    if (-not $list -or -not $list[0]) { $list = @($C) }
    @{
        id = $C.id; zh = $C.zh; orig = $C.orig; year = $C.year; kind = $C.kind
        poster = $C.poster; overview = $C.overview; url = $C.url
        votes = $C.votes; pop = $C.pop
        all = $list
    }
}

<#
  按需取简介。TMDB 在 language=zh-CN 且没有中文翻译时会返回空字符串，
  而那正是最需要简介来辨别是哪一部的场合，所以中文空了就退回英文。
  只在界面上点开某个候选时才调用，不拖慢扫描；结果做进程内缓存。
#>
$script:OverviewCache = @{}
function Get-TmdbOverview($Kind, $Id) {
    $key = "$Kind/$Id"
    if ($script:OverviewCache.ContainsKey($key)) { return $script:OverviewCache[$key] }
    $txt = $null
    foreach ($lang in @("zh-CN", "en-US")) {
        $r = Invoke-Tmdb "/$Kind/$Id" @{ language = $lang }
        if ($r -and $r.overview -and $r.overview.Trim()) {
            $txt = $r.overview.Trim()
            if ($lang -ne "zh-CN") { $txt = "（TMDB 无中文简介，以下为英文）`r`n$txt" }
            break
        }
    }
    if (-not $txt) { $txt = "（TMDB 上这一条没有简介）" }
    $script:OverviewCache[$key] = $txt
    $txt
}

<#
  解析用户手输/粘贴的 TMDB 标识，返回 @{ kind='movie'|'tv'; id='123' } 或 $null。
  支持：
    https://www.themoviedb.org/movie/1339713-obsession?language=en-US
    themoviedb.org/tv/117465
    tmdb-1339713
    1339713            （光数字时用 $DefaultKind）
#>
function Resolve-TmdbInput([string]$Text, [string]$DefaultKind = "movie") {
    if (-not $Text) { return $null }
    $s = $Text.Trim()
    if ($s -match '(?i)themoviedb\.org/(movie|tv)/(\d+)') {
        return @{ kind = $Matches[1].ToLower(); id = $Matches[2] }
    }
    if ($s -match '(?i)\b(movie|tv)[/\-](\d+)\b') {
        return @{ kind = $Matches[1].ToLower(); id = $Matches[2] }
    }
    if ($s -match '(?i)tmdb[\-: ]*(\d+)') { return @{ kind = $DefaultKind; id = $Matches[1] } }
    if ($s -match '^\s*(\d+)\s*$')        { return @{ kind = $DefaultKind; id = $Matches[1] } }
    $null
}

# @{ 季号 = 集数 }，只含正片季（>0）
function Get-TmdbSeasonMap($Id) {
    $r = Invoke-Tmdb "/tv/$Id" @{ language = "zh-CN" }
    $h = @{}
    if ($r) { foreach ($s in $r.seasons) { if ([int]$s.season_number -gt 0) { $h[[int]$s.season_number] = [int]$s.episode_count } } }
    $h
}

# ============================ 文件名解析 ============================
$script:NoisePatterns = @(
    '\d{3,4}\s*[xX×]\s*\d{3,4}', '\b(?:19|20)\d{2}\b', '\b\d{3,4}[pPiI]\b', '\b[248][kK]\b', '\b\d{1,2}bit\b',
    '\b[xXhH]\s*\.?\s*26[45]\b', '\bHEVC\b', '\bAVC\b', '\bAV1\b', '\bVP9\b', '\bDivX\b', '\bXviD\b',
    '\bAAC(?:x\d)?\b', '\bAC3\b', '\bEAC3\b', '\bDTS(?:-?HD)?(?:\s*MA)?\b', '\bFLAC(?:x\d)?\b', '\bOPUS\b',
    '\bTrueHD\b', '\bAtmos\b', '\bDDP?\+?\d?(?:\.\d)?\b', '\bMA\s*\d(?:\.\d)?\b', '\b\d\.\d\b',
    '\bBD(?:Rip|Remux|MV)?\b', '\bBlu-?Ray\b', '\bWEB-?DL\b', '\bWEB-?Rip\b', '\bHDTV\b', '\bDVDRip\b',
    '\bHDR\d*\b', '\bSDR\b', '\bUHD\b', '\bREMUX\b', '\bRemastered\b', '\bPROPER\b', '\bREPACK\b',
    '\b\d+\s*fps\b', '\bHi10P?\b', '\bMa10p\b', '\b\d?Audio[s]?\b', '\bASSx?\d?\b', '\bSRTx?\d?\b',
    '\bGB\b', '\bBIG5\b', '\bCHS\b', '\bCHT\b', '\bJPSC\b', '\bJPTC\b', '\bCHS&CHT\b', '\bCHS_CHT\b',
    '\bMULTi\b', '\bDUAL\b', '\bNF\b', '\bAMZN\b', '\bDSNP\b', '\bATVP\b', '\bMAX\b',
    '简繁英字幕', '简繁日字幕', '简繁字幕', '中日英字幕', '中日双语', '简体内嵌', '繁体内嵌',
    '国英多音轨', '国粤双语', '国语配音', '中字', '内封', '内嵌', '外挂', '双语字幕', '繁体字幕', '简体字幕'
)

<#
  -KeepYears：不剥四位年份。
  电影标题已经按年份切过一刀了，这里再剥就会误伤片名自带的数字 ——
  «Blade.Runner.2049.2017.1080p» 切完剩 “Blade Runner 2049”，
  再剥年份就变成 “Blade Runner”，于是搜到 1982 年那部。
#>
function Remove-Noise([string]$s, [switch]$KeepYears) {
    foreach ($p in $script:NoisePatterns) {
        if ($KeepYears -and $p -eq '\b(?:19|20)\d{2}\b') { continue }
        $s = [regex]::Replace($s, $p, ' ', 'IgnoreCase')
    }
    $s
}

# 返回 @{ S = <int|$null>; E = <int>; Rule = <string> } 或 $null
function Get-EpisodeNumber([string]$BaseName) {
    $n = Remove-Noise $BaseName
    $tries = @(
        @{ rx = '(?i)S(\d{1,2})\s*[._\-\s]*\s*E(\d{1,3})'; s = 1; e = 2; name = 'SxxExx' },
        @{ rx = '第\s*(\d{1,3})\s*[集话話]';                s = 0; e = 1; name = '第N集' },
        @{ rx = '(?i)(?:^|[^A-Za-z])E[Pp]?\s*[._\-]?\s*(\d{1,3})(?!\d)'; s = 0; e = 1; name = 'EPxx' },
        @{ rx = '\[\s*(\d{1,3})(?:\s*v\d)?\s*\]';           s = 0; e = 1; name = '[xx]' },
        @{ rx = '[\s._]-[\s._]*(\d{1,3})(?!\d)';            s = 0; e = 1; name = '- xx' },
        @{ rx = '(?:^|[\s._])(\d{1,3})(?=[\s._]|$)';        s = 0; e = 1; name = '独立数字' },
        @{ rx = '(?<!\d)(\d{1,3})\s*$';                     s = 0; e = 1; name = '结尾数字' }
    )
    foreach ($t in $tries) {
        # 同一规则内逐个匹配试过去：遇到 00 之类的无效值继续找下一个，而不是整条规则作废
        foreach ($m in [regex]::Matches($n, $t.rx)) {
            $ep = [int]$m.Groups[$t.e].Value
            if ($ep -lt 1) { continue }
            $se = if ($t.s -gt 0) { [int]$m.Groups[$t.s].Value } else { $null }
            return @{ S = $se; E = $ep; Rule = $t.name }
        }
    }
    $null
}

function Get-SeasonFromName([string]$Name) {
    if ($Name -match '(?i)\bS(?:eason)?\s*[._\-]?\s*(\d{1,2})\b') { return [int]$Matches[1] }
    if ($Name -match '第\s*([0-9一二三四五六七八九十]{1,3})\s*[季期部]') {
        $cn = @{ '一'=1;'二'=2;'三'=3;'四'=4;'五'=5;'六'=6;'七'=7;'八'=8;'九'=9;'十'=10 }
        $v = $Matches[1]
        if ($v -match '^\d+$') { return [int]$v }
        if ($cn.ContainsKey($v)) { return $cn[$v] }
    }
    if ($Name -match '(?i)\b(?:Specials?|SP|OVA|OAD|特典|花絮)\b') { return 0 }
    $null
}

function Get-IdHint([string]$Name) {
    if ($Name -match '\{\s*(tmdb|tvdb|imdb)\s*-\s*([^}\s]+)\s*\}') { return @{ src = $Matches[1].ToLower(); id = $Matches[2] } }
    $null
}

function Get-YearHint([string]$Name) {
    $ms = [regex]::Matches($Name, '(?<!\d)((?:19|20)\d{2})(?!\d)')
    if ($ms.Count -gt 0) { return $ms[$ms.Count - 1].Groups[1].Value }
    $null
}

<#
  从文件名/文件夹名里抠出用于 TMDB 搜索的标题。
  -SplitAtYear 用于电影：文件名里有年份时，年份**之前**的部分就是片名。
  这比逐个剥噪音可靠得多 —— 只靠剥噪音的话 MA / 散落数字 / 压制组后缀会残留，
  «Obsession 2025 1080p MA WEB-DL DDP5 1 Atmos H 264-BYNDR» 会被拼成 “Obsession MA 1 -BYNDR”，搜不到。
  多个像年份的 token 时取最后一个，这样 «Blade Runner 2049 2017 1080p» 能切成 “Blade Runner 2049”。
#>
<#
  从名字里提取用于 TMDB 搜索的剧名/片名。

  -SplitAtYear   电影用：在最后一个年份处截断（年份之后全是压制信息）
  -FromFileName  剧集**平铺文件**用：文件名带集号，必须额外截掉集号那一段。
                 文件夹名不需要这个开关 —— 文件夹名本来就不带集号，
                 对文件夹加了反而会削掉名字里合法的数字。
#>
function Get-SearchTitle([string]$Name, [switch]$SplitAtYear, [switch]$FromFileName) {
    $t = $Name -replace '\{[^}]*\}', ' '
    $t = [regex]::Replace($t, '^\s*\[[^\]]*\]', ' ')      # 开头的压制组标记
    $keepYears = $false
    if ($SplitAtYear) {
        $ms = [regex]::Matches($t, '(?<!\d)((?:19|20)\d{2})(?!\d)')
        if ($ms.Count -gt 0) { $t = $t.Substring(0, $ms[$ms.Count - 1].Index); $keepYears = $true }
    }
    $t = Remove-Noise $t -KeepYears:$keepYears
    $t = $t -replace '\[[^\]]*\]', ' ' -replace '\([^)]*\)', ' ' -replace '【[^】]*】', ' '
    $t = $t -replace '[._]+', ' '
    # SxxExx 连写必须单独处理：下面那条靠 \b 的规则对 "S02E03" 一个都匹配不上
    # ——「2」和「E」之间没有单词边界，所以 \bS\d{1,2}\b 和 \bE\d{1,3}\b 都不成立。
    # 文件夹名很少这么写，但平铺文件「某剧 - S02E03.mkv」是最常见的形态。
    $t = $t -replace '(?i)\bS\d{1,2}[\s_\-]*E\d{1,3}(?:[\s_\-]*E?\d{1,3})?\b', ' '
    $t = $t -replace '(?i)\b(?:S\d{1,2}|Season\s*\d{1,2}|E\d{1,3}|EP\d{1,3}|Complete|Fin|END)\b', ' '
    $t = $t -replace '第\s*[0-9一二三四五六七八九十]{1,3}\s*[季期部集话話]', ' '
    $t = ($t -replace '\s{2,}', ' ').Trim(" -_.·、")

    if ($FromFileName) {
        # SxxExx / EPxx / 第N集 / [04] 上面几步已经清掉了，剩下没人管的是
        # 「剧名 - 04」和「剧名 04」这两种。
        #
        # 只截「数值恰好等于识别出的集号」的那一段，不做通用的"去掉结尾数字"——
        # 否则名字本身带数字的剧会被削光。反例：Gundam 00 - 01 先截掉 "- 01"
        # 之后，绝不能再把 "00" 当集号截掉。
        $ep = Get-EpisodeNumber $Name
        if ($ep) {
            $rx = '[\s._]+(?:-[\s._]*)?0*' + [regex]::Escape([string]$ep.E) + '(?:\s*v\d+)?\s*$'
            $cut = ([regex]::Replace($t, $rx, ' ') -replace '\s{2,}', ' ').Trim(" -_.·、")
            # 截完不能变成空 —— 那说明整个名字就是个数字，宁可原样拿去搜
            if ($cut) { $t = $cut }
        }
    }
    $t
}

function Format-SafeName([string]$s) {
    $s = $s -replace '[<>:"/\\|?*]', ' ' -replace '：', ' '
    $s = $s -replace '[\x00-\x1F]', ''
    ($s -replace '\s{2,}', ' ').Trim(" .")
}

function Get-DisplayTitle($Cand) {
    if ($Cand.zh -and $Cand.orig -and ($Cand.zh -ne $Cand.orig)) { "$($Cand.zh) $($Cand.orig)" }
    elseif ($Cand.zh) { $Cand.zh }
    else { $Cand.orig }
}

function Format-FolderName($Cand) {
    Format-SafeName ("{0} ({1}) {{tmdb-{2}}}" -f (Get-DisplayTitle $Cand), $Cand.year, $Cand.id)
}

<#
  库里已经有同一部作品的文件夹时，沿用现成的名字。
  否则给在追的番补新集会建出第二个文件夹 —— 比如手工建的
  「地狱乐 Hell's Paradise (2023) {tmdb-117465}」和 TMDB 原名生成的
  「地狱乐 地獄楽 (2023) {tmdb-117465}」会并存。

  除了 tmdb 提示，还要认 tvdb / imdb 提示的目录（Plex 三种都认）。
  真实案例：「攻壳机动队 THE GHOST IN THE SHELL (2026) {tvdb-450475}」——
  本工具搜 TMDB 拿到的是 tmdb-255358，只按 tmdb 后缀比对就会在旁边再建一个目录。
#>
function Resolve-ExistingFolder([string]$LibPath, $Cand, [string]$Fallback) {
    if (-not (Test-Path -LiteralPath $LibPath)) { return $Fallback }
    $dirs = @(Get-ChildItem -LiteralPath $LibPath -Directory -ErrorAction SilentlyContinue)

    $pat = "{tmdb-$($Cand.id)}"
    foreach ($d in $dirs) {
        if ($d.Name.EndsWith($pat)) { return $d.Name }
    }

    # 兜底：库里可能是 tvdb/imdb 命名的目录，桥接一次确认是不是同一部。
    # 只在上面没命中时才发请求 —— 库里本来就是 tmdb 命名的话零额外开销。
    foreach ($d in $dirs) {
        if ($d.Name -match '\{(tvdb|imdb)-((?:tt)?\d+)\}\s*$') {
            $mapped = Get-TmdbIdFromExternal $Matches[1] $Matches[2] $Cand.kind
            if ($mapped -and $mapped -eq [int]$Cand.id) { return $d.Name }
        }
    }
    $Fallback
}

<#
  剧集文件的短名：如果这部剧已经有集在库里，沿用它们的命名风格，
  免得出现「地狱乐 - S01E12.mp4」和「地狱乐 Hell's Paradise - S01E13.mp4」混在一起。
#>
function Resolve-ExistingShortName([string]$ShowPath, [string]$Fallback) {
    if (-not (Test-Path -LiteralPath $ShowPath)) { return $Fallback }
    # 直接从配置取扩展名，不依赖 Sync-EngineState 先跑过。
    # 之前用 $script:VidExt 埋了个隐藏的调用顺序依赖：单独调这个函数时
    # 该变量还是空的，于是所有文件都被跳过、静默返回 Fallback。
    $vid = Get-VidExt
    # 季目录只认 Plex 要求的 'Season NN' 大写形式。
    # Linux 文件系统大小写敏感，'season 01' 是另一个目录，不应被当成季目录。
    foreach ($sd in @(Get-ChildItem -LiteralPath $ShowPath -Directory -ErrorAction SilentlyContinue |
                      Where-Object { $_.Name -cmatch '^Season \d{2}$' } | Sort-Object Name)) {
        foreach ($f in @(Get-ChildItem -LiteralPath $sd.FullName -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
            if ($vid -notcontains $f.Extension.ToLower()) { continue }
            if ($f.BaseName -match '^(.+?) - S\d{2}E\d{2}') { return $Matches[1] }
        }
    }
    $Fallback
}

# 剧集短名：去掉尾部的 (年份) {tmdb-id}
function Get-ShortName([string]$FolderName) {
    Format-SafeName ([regex]::Replace($FolderName, '\s*\((?:19|20)\d{2}\)\s*\{[^}]*\}\s*$', ''))
}

function Get-SubtitleLang([string]$Name) {
    if ($Name -match '(?i)[.\[_\-](?:sc|chs|gb|simplified|zh-hans)[.\]_\-]' -or $Name -match '简') { return "zh-Hans" }
    if ($Name -match '(?i)[.\[_\-](?:tc|cht|big5|traditional|zh-hant)[.\]_\-]' -or $Name -match '繁') { return "zh-Hant" }
    if ($Name -match '(?i)[.\[_\-](?:en|eng|english)[.\]_\-]') { return "en" }
    if ($Name -match '(?i)[.\[_\-](?:jp|jpn|japanese)[.\]_\-]') { return "ja" }
    $null
}

<#
  ============================ 未完成下载防护 ============================
  三道防护：扩展名黑名单 → 独占打开 → 体积稳定性采样。

  ⚠ 平台差异：「独占打开」这一道在 Linux/macOS 上基本无效 ——
  这些系统默认不做强制文件锁（mandatory locking），正在被写入的文件
  照样能以 FileShare.None 打开成功。所以非 Windows 平台只剩黑名单 +
  体积采样两道，采样间隔也相应放长（配置项 StabilitySampleMs，
  Windows 默认 1200ms / 其它 3000ms）。
  结论：Linux 上建议等下载完全结束再扫描，别指望工具能拦住。
#>
function Test-FileReady([System.IO.FileInfo]$File) {
    if ($script:BadExt -contains $File.Extension.ToLower()) {
        return @{ ok = $false; why = "临时/未完成下载文件（$($File.Extension)）" }
    }
    if ($script:PlatIsWin) {
        try { $fs = [System.IO.File]::Open($File.FullName, 'Open', 'Read', 'None'); $fs.Close() }
        catch { return @{ ok = $false; why = "文件被占用，可能正在下载或播放" } }
    }
    $wait = $script:SampleMs
    if ($wait -le 0) { $wait = if ($script:PlatIsWin) { 1200 } else { 3000 } }
    $a = $File.Length
    Start-Sleep -Milliseconds $wait
    try { $b = (Get-Item -LiteralPath $File.FullName).Length } catch { return @{ ok = $false; why = "读取体积失败" } }
    if ($a -ne $b) { return @{ ok = $false; why = "体积仍在变化，正在下载中" } }
    @{ ok = $true; why = $null }
}

<#
  置信度判定（电影/剧集共用）。返回 @{ pick=<选中的候选>; conf='高'|'低'; note=<说明> }

  保守尺度：只有「同名 且 |年份差| ≤ 1」的候选**恰好 1 个**时才算高置信。
  为什么允许差 1 年：文件名年份和 TMDB 主发行年经常差一年（抢先版、跨年上映）。
  为什么要求恰好 1 个：Obsession 这种三部同名同期的，任何自动选择都可能选错，
  必须让人看海报/简介/链接自己定。
#>
function Get-MatchConfidence($Cands, $YearHint, $SrcLabel) {
    $cands = @($Cands)
    if ($cands.Count -eq 0) { return @{ pick = $null; conf = "低"; note = "TMDB 无结果" } }
    if ($cands.Count -eq 1) { return @{ pick = $cands[0]; conf = "高"; note = "TMDB 唯一候选" } }

    $exact = @($cands | Where-Object { $_.titleExact })
    # 撞名风险：除了 TMDB 首选之外还有别的候选跟搜索词字面同名
    # （典型是重制版 / 真人版，比如 Cowboy Bebop 1998 动画 vs 2021 真人版）
    $rivals = @($cands | Where-Object { $_.titleExact -and $_.id -ne $cands[0].id })

    if ($YearHint) {
        $near = @($exact | Where-Object { $_.yearDelta -ne $null -and $_.yearDelta -le 1 })
        if ($near.Count -eq 1) {
            $d = $near[0].yearDelta
            $extra = if ($d -eq 0) { "年份一致" } else { "年份差 $d 年（$SrcLabel $YearHint / TMDB $($near[0].year)）" }
            return @{ pick = $near[0]; conf = "高"; note = "$($cands.Count) 个候选里只有 1 个同名且$extra" }
        }
        if ($near.Count -gt 1) {
            return @{ pick = $cands[0]; conf = "低"; note = "有 $($near.Count) 个同名候选年份都接近（$(($near | ForEach-Object { $_.year }) -join '/')），必须人工确认" }
        }
        return @{ pick = $cands[0]; conf = "低"; note = "没有同名且年份接近的候选（$SrcLabel 写 $YearHint），共 $($cands.Count) 个候选" }
    }

    <#
      没有年份提示（剧集文件夹常见）：默认信 TMDB 首选，但要防两种撞名。
      不能反过来「挑那个字面同名的」—— 罗马音/英文搜索词跟 TMDB 的中文名+日文原名
      都不会字面相等，那样反而会把真人版顶到动画前面。
      实测：搜 tv «Cowboy Bebop»，TMDB 首选是 2021 真人版（票数 482 / 热度 7.3），
      1998 动画排第 2 却有 票数 1982 / 热度 23.6 —— 用热度落差就能识别出来。
    #>
    $hottest = ($cands | Sort-Object -Property pop -Descending)[0]
    if ($hottest.id -ne $cands[0].id -and $cands[0].pop -gt 0 -and $hottest.pop -ge ($cands[0].pop * 2)) {
        return @{ pick = $hottest; conf = "低"
                  note = "TMDB 首选是「$($cands[0].zh)($($cands[0].year))」，但「$($hottest.zh)($($hottest.year))」热度高得多（$([int]$hottest.votes) 票 vs $([int]$cands[0].votes) 票），已改选后者，请人工确认" }
    }
    if ($rivals.Count -gt 0) {
        $names = ($rivals | ForEach-Object { "$($_.zh)($($_.year))" }) -join '、'
        return @{ pick = $cands[0]; conf = "低"; note = "还有同名候选 $names（可能是重制版/真人版），请人工确认" }
    }
    @{ pick = $cands[0]; conf = "高"; note = "TMDB 首选，无同名竞争候选（共 $($cands.Count) 个）" }
}

# ============================ 建计划 ============================
function New-PlanRow($Kind, $Old, $New, $Conf, $Note, $Cand, $Group) {
    [PSCustomObject]@{
        选中 = ($Conf -eq "高"); 类型 = $Kind; 源 = $Old; 新路径 = $New
        置信度 = $Conf; 说明 = $Note
        分组 = $Group
        海报 = if ($Cand) { $Cand.poster } else { $null }
        候选 = $Cand
    }
}

# ==================== 改选候选（四个前端共用） ====================
<#
  这一段以前在 GUI / Web / TUI / CLI 里各写了一遍，并且已经开始漂移 ——
  GUI 那份重建候选时漏掉了 kind/overview/url，另外三份没漏。
  收进引擎，前端只负责取用户的输入和刷界面。
#>

# 取这一行对应的 TMDB 类型
function Get-RowTmdbKind($Row) {
    if ($Row -and $Row.类型 -eq '剧集') { 'tv' } else { 'movie' }
}

<#
  用户在「粘 TMDB 链接/ID，或输关键词重新搜索」里敲的东西有两种可能：
    - TMDB 链接 / tmdb-123 / 纯数字 → 按 ID 精确取那一条
    - 其它任何文字                  → 当搜索词重新搜一遍

  第二种是「高置信也允许改」的关键：置信度为高的行有两类候选列表只有一项
  ——「TMDB 唯一候选」和「名字里写了 tmdb-ID」—— 没有别的可选，
  只能靠重新搜索把候选列表换掉。
#>
function Resolve-CandidateInput($Row, [string]$Text) {
    $t = ([string]$Text).Trim()
    if (-not $Row -or -not $Row.候选) { return @{ mode = 'none'; error = '这一行不需要指定候选' } }
    if (-not $t) { return @{ mode = 'none'; error = '先输入 TMDB 链接、ID，或搜索关键词' } }
    $kind = Get-RowTmdbKind $Row

    $parsed = Resolve-TmdbInput $t $kind
    if ($parsed) {
        $got = Get-TmdbById $parsed.kind $parsed.id
        if (-not $got) { return @{ mode = 'none'; error = "TMDB 上找不到 $($parsed.kind)/$($parsed.id)，确认类型和 ID 对不对" } }
        return @{ mode = 'id'; cand = $got }
    }

    # 关键词搜索：绝不带年份过滤，理由见 Search-Tmdb 上方的注释
    $found = @(Search-Tmdb $kind $t $null)
    if (-not $found.Count) { return @{ mode = 'none'; error = "搜「$t」没有结果，换个说法试试（也可以直接粘 TMDB 链接）" } }
    @{ mode = 'search'; cands = $found; query = $t }
}

# 把新取到的候选并进这一行的候选列表（新的排前面，按 id 去重），返回合并后的列表
function Merge-RowCandidates($Row, $NewCands) {
    if (-not $Row -or -not $Row.候选) { return @() }
    $incoming = @(@($NewCands) | Where-Object { $_ -and $_.id })
    $existing = @(@($Row.候选.all) | Where-Object { $_ -and $_.id })
    $seen = @{}
    $merged = @()
    foreach ($c in (@($incoming) + @($existing))) {
        $k = [string]$c.id
        if ($seen.ContainsKey($k)) { continue }
        $seen[$k] = $true
        $merged += $c
    }
    if (-not $merged.Count) { return @() }
    $Row.候选 = New-CandFromTmdb $Row.候选 $merged
    @($merged)
}

<#
  把 $Picked 套用到「同一部作品」的所有计划行（含跟随的字幕行），
  返回 @{ Changed; OldFolder; NewFolder; Same }。

  两个必须保住的行为：
  1. $Picked 为 $null 时什么都不做。以前前端会把 $null 送进 Format-FolderName，
     生成「 () {tmdb-}」这种垃圾目录名 —— 那是真能落到磁盘上的。
  2. 选中的就是当前候选时（Same）不改路径，但**仍然算一次人工确认**：
     置信度提为高并勾上。否则用户粘的 ID 恰好等于自动选中的那个时，
     界面上什么反应都没有。
#>
function Set-PlanCandidate($Plan, $Row, $Picked, [switch]$Manual) {
    if (-not $Row -or -not $Row.候选) { return @{ Changed = 0; Same = $true; Error = '这一行不需要选候选（字幕跟随主视频）' } }
    if (-not $Picked -or -not $Picked.id) { return @{ Changed = 0; Same = $true; Error = '没有可用的候选' } }

    $oldFolder = Format-FolderName $Row.候选
    $newFolder = Format-FolderName $Picked
    $why = if ($Manual) { "手动指定" } else { "人工确认" }

    $allCands = @($Row.候选.all)
    if (-not $allCands -or -not $allCands[0]) { $allCands = @($Picked) }

    $n = 0
    foreach ($r in @($Plan)) {
        if (-not $r.新路径.Contains($oldFolder)) { continue }
        if ($oldFolder -ne $newFolder) {
            $r.新路径 = $r.新路径.Replace($oldFolder, $newFolder)
            if ($r.分组) { $r.分组 = $r.分组.Replace($oldFolder, $newFolder) }
        }
        # 字幕行没有候选对象，但路径要跟着主视频改
        if ($r.候选) {
            $r.候选 = New-CandFromTmdb $Picked $allCands
            $r.海报 = $Picked.poster
        }
        $r.置信度 = "高"; $r.说明 = "$why tmdb-$($Picked.id)"; $r.选中 = $true
        $n++
    }
    @{ Changed = $n; OldFolder = $oldFolder; NewFolder = $newFolder; Same = ($oldFolder -eq $newFolder) }
}

function New-IntakePlan {
    param([scriptblock]$OnProgress)
    $script:ProgressCb = $OnProgress
    $cfg = Sync-EngineState
    if (-not $cfg.MediaRoot) { return @{ Rows = @(); Skips = @("尚未配置媒体库根目录，请先在「设置」里指定") } }
    Initialize-IntakePlan_Reset
    Initialize-IntakeDirs
    $rows  = New-Object System.Collections.ArrayList
    $skips = New-Object System.Collections.ArrayList
    $sep   = [IO.Path]::DirectorySeparatorChar

    # 「被看过」的源文件全路径（小写）。计划行和跳过说明都算看过；
    # 扫描末尾拿它和投放区实际内容对账，差集就是漏检，见函数末尾的兜底核对。
    $accounted = @{}

    # 先把投放区里的临时/未完成下载文件明确报出来，否则它们会被静默忽略、用户不知道有东西留下
    foreach ($bf in @(Get-ChildItem -LiteralPath $script:Inbox -Recurse -File -Force -ErrorAction SilentlyContinue)) {
        if ($script:BadExt -contains $bf.Extension.ToLower()) {
            [void]$skips.Add("留在投放区 $($bf.Name)：临时/未完成下载文件（$($bf.Extension)），等下载完成后重新扫描")
        }
    }

    # ---------- 电影 ----------
    $mvRoot = Join-Path $script:Inbox $script:LibMovie
    if (Test-Path -LiteralPath $mvRoot) {
        $mvFiles = @(Get-ChildItem -LiteralPath $mvRoot -Recurse -File)
        $mvIdx = 0
        foreach ($f in $mvFiles) {
            $mvIdx++
            if ($script:VidExt -notcontains $f.Extension.ToLower()) { continue }
            $accounted[$f.FullName.ToLowerInvariant()] = $true   # 见函数末尾的兜底核对
            Report-Progress "movie" $mvIdx $mvFiles.Count "查询 TMDB：$($f.Name)"
            $ready = Test-FileReady $f
            if (-not $ready.ok) { [void]$skips.Add("跳过 $($f.Name)：$($ready.why)"); continue }

            $rel = $f.FullName.Substring($mvRoot.Length + 1)
            # 分类子目录可选：MovieCategories 为空时电影直接放库根下
            $cat = if ($rel.Contains($sep)) { $rel.Split($sep)[0] } else { "" }

            $hint = Get-IdHint $f.BaseName
            $cand = $null; $conf = "低"; $note = ""
            if ($hint -and $hint.src -eq "tmdb") {
                # 以前这里直接把 Get-TmdbById 的结果当候选用，没有 all 字段，
                # 界面上的候选列表就成了一个空白项。走 New-CandFromTmdb 统一处理。
                $got = Get-TmdbById "movie" $hint.id
                if (-not $got) { [void]$skips.Add("跳过 $($f.Name)：tmdb-$($hint.id) 查不到"); continue }
                $conf = "高"; $note = "用文件名里的 tmdb-$($hint.id)"
                $cand = New-CandFromTmdb $got
            } elseif ($hint -and ($hint.src -eq "tvdb" -or $hint.src -eq "imdb")) {
                $mapped = Get-TmdbIdFromExternal $hint.src $hint.id "movie"
                if (-not $mapped) {
                    [void]$skips.Add("跳过 $($f.Name)：$($hint.src)-$($hint.id) 在 TMDB 上找不到对应条目"); continue
                }
                $got = Get-TmdbById "movie" $mapped
                if (-not $got) { [void]$skips.Add("跳过 $($f.Name)：tmdb-$mapped 查不到"); continue }
                $conf = "高"; $note = "$($hint.src)-$($hint.id) 桥接到 tmdb-$mapped"
                $cand = New-CandFromTmdb $got
            } else {
                $title = Get-SearchTitle $f.BaseName -SplitAtYear
                $yr    = Get-YearHint $f.BaseName
                # @() 必须加：PowerShell 会把单元素数组展开成裸 hashtable，
                # 那样 .Count 会返回键数量（5）、[0] 会是 $null
                $cands = @(Search-Tmdb "movie" $title $yr)
                if ($cands.Count -eq 0) { [void]$skips.Add("跳过 $($f.Name)：TMDB 无结果（搜索词「$title」）"); continue }
                $verdict = Get-MatchConfidence $cands $yr "文件名"
                $conf = $verdict.conf; $note = $verdict.note
                $cand = New-CandFromTmdb $verdict.pick $cands
            }
            $catDir = Join-Path $script:Root $script:LibMovie
            if ($cat) { $catDir = Join-Path $catDir $cat }
            $folder = Resolve-ExistingFolder $catDir $cand (Format-FolderName $cand)
            $dest   = Join-Path $catDir $folder
            $group  = $dest.Substring($script:Root.Length).TrimStart($sep)
            [void]$rows.Add((New-PlanRow "电影" $f.FullName (Join-Path $dest "$folder$($f.Extension)") $conf $note $cand $group))

            foreach ($s in @(Get-ChildItem -LiteralPath $f.DirectoryName -File)) {
                if ($script:SubExt -notcontains $s.Extension.ToLower()) { continue }
                if (-not $s.BaseName.StartsWith($f.BaseName)) { continue }
                $lang = Get-SubtitleLang $s.Name
                $sfx  = if ($lang) { ".$lang" } else { "" }
                [void]$rows.Add((New-PlanRow "字幕" $s.FullName (Join-Path $dest "$folder$sfx$($s.Extension)") $conf "跟随主视频" $null $group))
            }
        }
    }

    # ---------- 剧集 ----------
    foreach ($lib in @($script:LibAnime, $script:LibTv)) {
        if (-not $lib) { continue }
        $libRoot = Join-Path $script:Inbox $lib
        if (-not (Test-Path -LiteralPath $libRoot)) { continue }
        <#
          投放区里两种放法都要支持：
            _入库\动画\<剧名文件夹>\...      —— 一部剧一个文件夹
            _入库\动画\某剧 - 04.mkv          —— 直接平铺，没建文件夹
          以前这里只枚举目录（而电影分支用的是 -Recurse -File），平铺文件
          既不产生计划行也不产生跳过说明，界面只能报「没有新内容」。
          平铺文件按「ID 提示或推断出的剧名」分组，每组只查一次 TMDB。
        #>
        $jobs = @()
        foreach ($d in @(Get-ChildItem -LiteralPath $libRoot -Directory)) {
            # 单元在建 job 时就定下来：剧集根目录本身（若有平铺视频）+ 每个一级子目录。
            # 这样即使这个 job 后面因为查不到 TMDB 被跳过，也能知道它「管」哪些文件，
            # 兜底核对就不会把它们当成漏检再报一遍。
            $du = @()
            $rootVids = @(Get-ChildItem -LiteralPath $d.FullName -File |
                          Where-Object { $script:VidExt -contains $_.Extension.ToLower() } | Sort-Object Name)
            if ($rootVids.Count -gt 0) {
                $du += ,@{ files = $rootVids; season = (Get-SeasonFromName $d.Name); perFileSeason = $false }
            }
            foreach ($sd in @(Get-ChildItem -LiteralPath $d.FullName -Directory)) {
                $dv = @(Get-ChildItem -LiteralPath $sd.FullName -File |
                        Where-Object { $script:VidExt -contains $_.Extension.ToLower() } | Sort-Object Name)
                if ($dv.Count -gt 0) {
                    $du += ,@{ files = $dv; season = (Get-SeasonFromName $sd.Name); perFileSeason = $false }
                }
            }
            $jobs += ,@{ label = "$lib$sep$($d.Name)"; nameFor = $d.Name; fromFile = $false; units = $du }
        }
        $loose = @(Get-ChildItem -LiteralPath $libRoot -File |
                   Where-Object { $script:VidExt -contains $_.Extension.ToLower() } | Sort-Object Name)
        if ($loose.Count -gt 0) {
            $groups = @{}
            foreach ($lf in $loose) {
                $lh  = Get-IdHint $lf.BaseName
                $key = if ($lh) { "$($lh.src)-$($lh.id)" } else { Get-SearchTitle $lf.BaseName -FromFileName }
                if (-not $key) { $key = $lf.BaseName }
                if (-not $groups.ContainsKey($key)) { $groups[$key] = New-Object System.Collections.ArrayList }
                [void]$groups[$key].Add($lf)
            }
            foreach ($k in @($groups.Keys | Sort-Object)) {
                $gf = @($groups[$k])
                # 平铺文件没有目录名可以取季号，改成逐个文件从文件名判断
                $jobs += ,@{ label = "$lib$sep$($gf[0].Name)（平铺 $($gf.Count) 个文件）"
                             nameFor = $gf[0].BaseName; fromFile = $true
                             units = @(@{ files = $gf; season = $null; perFileSeason = $true }) }
            }
        }

        $jobIdx = 0
        foreach ($job in $jobs) {
            $jobIdx++
            Report-Progress "tv" $jobIdx $jobs.Count "查询 TMDB：$($job.label)"

            # 先记账：这个 job 管到的文件，无论后面成功还是被跳过，都不算「漏检」
            foreach ($u0 in @($job.units)) {
                foreach ($f0 in @($u0.files)) { $accounted[$f0.FullName.ToLowerInvariant()] = $true }
            }

            $hint = Get-IdHint $job.nameFor
            $cand = $null; $baseConf = "低"; $baseNote = ""
            if ($hint -and $hint.src -eq "tmdb") {
                $got = Get-TmdbById "tv" $hint.id
                if (-not $got) { [void]$skips.Add("跳过 $($job.label)：tmdb-$($hint.id) 查不到"); continue }
                $baseConf = "高"; $baseNote = "用名字里的 tmdb-$($hint.id)"
                $cand = New-CandFromTmdb $got
            } elseif ($hint -and ($hint.src -eq "tvdb" -or $hint.src -eq "imdb")) {
                # 以前这里直接跳过。改成先桥接成 tmdb ID，桥接不了才跳过。
                $mapped = Get-TmdbIdFromExternal $hint.src $hint.id "tv"
                if (-not $mapped) {
                    [void]$skips.Add("跳过 $($job.label)：$($hint.src)-$($hint.id) 在 TMDB 上找不到对应条目")
                    continue
                }
                $got = Get-TmdbById "tv" $mapped
                if (-not $got) { [void]$skips.Add("跳过 $($job.label)：tmdb-$mapped 查不到"); continue }
                $baseConf = "高"; $baseNote = "$($hint.src)-$($hint.id) 桥接到 tmdb-$mapped"
                $cand = New-CandFromTmdb $got
            } else {
                $srcLabel = if ($job.fromFile) { "文件名" } else { "文件夹" }
                $title = Get-SearchTitle $job.nameFor -FromFileName:([bool]$job.fromFile)
                $yr    = Get-YearHint $job.nameFor
                $cands = @(Search-Tmdb "tv" $title $yr)   # @() 见上方说明
                if ($cands.Count -eq 0) { [void]$skips.Add("跳过 $($job.label)：TMDB 无结果（搜索词「$title」）"); continue }
                $verdict = Get-MatchConfidence $cands $yr $srcLabel
                $baseConf = $verdict.conf; $baseNote = $verdict.note
                $cand = New-CandFromTmdb $verdict.pick $cands
            }
            if ($job.fromFile) { $baseNote = "$baseNote；文件平铺在库根目录，按文件名推断剧名" }

            $libDir    = Join-Path $script:Root $lib
            $folder    = Resolve-ExistingFolder $libDir $cand (Format-FolderName $cand)
            $showPath  = Join-Path $libDir $folder
            $shortName = Resolve-ExistingShortName $showPath (Get-ShortName $folder)
            if ($folder -ne (Format-FolderName $cand)) { $baseNote = "$baseNote；沿用库里已有的文件夹和命名" }
            $seasonMap = Get-TmdbSeasonMap $cand.id

            foreach ($u in @($job.units)) {
                $uSeason = $u.season
                foreach ($v in @($u.files)) {
                    if ($u.perFileSeason) { $uSeason = Get-SeasonFromName $v.BaseName }
                    $ready = Test-FileReady $v
                    if (-not $ready.ok) { [void]$skips.Add("跳过 $($v.Name)：$($ready.why)"); continue }

                    $ep = Get-EpisodeNumber $v.BaseName
                    if (-not $ep) { [void]$skips.Add("跳过 $($v.Name)：解析不出集号"); continue }

                    $conf = $baseConf; $note = $baseNote
                    $s = 1; $e = $ep.E
                    if ($ep.S -ne $null)       { $s = $ep.S }
                    elseif ($uSeason -ne $null) { $s = $uSeason }
                    else {
                        # 跨季连续编号修正
                        if ($seasonMap.Count -gt 1) {
                            $acc = 0; $mapped = $false
                            foreach ($sn in @($seasonMap.Keys | Sort-Object)) {
                                $cnt = $seasonMap[$sn]
                                if ($e -le $acc + $cnt) { $s = $sn; $e = $e - $acc; $mapped = $true; break }
                                $acc += $cnt
                            }
                            if ($mapped -and $s -ne 1) { $note = "$note；连续编号 $($ep.E) 按 TMDB 季结构拆到 S$('{0:00}' -f $s)" }
                            if (-not $mapped) { $conf = "低"; $note = "$note；集号 $($ep.E) 超出 TMDB 季结构总集数" }
                        }
                    }
                    # 集号超出该季集数
                    if ($seasonMap.ContainsKey($s) -and $e -gt $seasonMap[$s]) {
                        $conf = "低"; $note = "$note；S$('{0:00}' -f $s) 只有 $($seasonMap[$s]) 集，本条是 E$e"
                    }

                    $tag     = "S{0:00}E{1:00}" -f $s, $e
                    $seaDir  = "Season {0:00}" -f $s
                    $seaPath = Join-Path $showPath $seaDir
                    $grp     = Join-Path (Join-Path $lib $folder) $seaDir
                    [void]$rows.Add((New-PlanRow "剧集" $v.FullName (Join-Path $seaPath "$shortName - $tag$($v.Extension)") $conf "$note（$($ep.Rule)）" $cand $grp))

                    foreach ($sb in @(Get-ChildItem -LiteralPath $v.DirectoryName -File)) {
                        if ($script:SubExt -notcontains $sb.Extension.ToLower()) { continue }
                        if (-not $sb.BaseName.StartsWith($v.BaseName)) { continue }
                        $lang = Get-SubtitleLang $sb.Name
                        $sfx  = if ($lang) { ".$lang" } else { "" }
                        [void]$rows.Add((New-PlanRow "字幕" $sb.FullName (Join-Path $seaPath "$shortName - $tag$sfx$($sb.Extension)") $conf "跟随主视频" $null $grp))
                    }
                }
            }
        }
    }

    <#
      兜底核对：投放区里凡是既没进计划、也没有对应跳过说明的视频文件，逐个报出来。

      这条不是为某个具体 bug 写的，是个结构性防护 —— 让「漏检」永远不会表现成
      「扫描完告诉你没有新内容」。剧集分支以前只枚举目录，平铺文件就是这样被
      静默吞掉的：既不在 Rows 里，也不在 Skips 里，用户无从判断到底发生了什么。
    #>
    foreach ($r in $rows) { $accounted[$r.源.ToLowerInvariant()] = $true }
    $libNames = @(@($script:LibMovie, $script:LibAnime, $script:LibTv) | Where-Object { $_ })
    foreach ($vf in @(Get-ChildItem -LiteralPath $script:Inbox -Recurse -File -Force -ErrorAction SilentlyContinue)) {
        if ($script:VidExt -notcontains $vf.Extension.ToLower()) { continue }
        if ($accounted.ContainsKey($vf.FullName.ToLowerInvariant())) { continue }

        $rel   = $vf.FullName.Substring($script:Inbox.Length).TrimStart($sep)
        $parts = @($rel.Split($sep))
        $libList = ($libNames | ForEach-Object { "「$_」" }) -join '、'
        $why = if ($parts.Count -le 1) {
            "直接放在投放区根目录下，没放进任何库目录（要放进 $libList 之一）"
        } elseif ($libNames -notcontains $parts[0]) {
            "顶层目录「$($parts[0])」不是已配置的库目录（只认 $libList）"
        } else {
            "所在层级超出扫描范围（剧集只扫「库${sep}剧名${sep}」和「库${sep}剧名${sep}子目录${sep}」两层）"
        }
        [void]$skips.Add("未处理 $rel：$why")
    }

    @{ Rows = @($rows); Skips = @($skips) }
}

function Initialize-IntakePlan_Reset { }

# ============================ 校验 ============================
function Test-IntakePlan($Rows) {
    Sync-EngineState | Out-Null
    $err = @(); $seen = @{}
    $maxLen = Get-MaxPathLength      # Windows 260 / 其它平台 4096
    $rootPrefix = $script:Root
    if (-not $rootPrefix.EndsWith([string][IO.Path]::DirectorySeparatorChar)) {
        $rootPrefix += [IO.Path]::DirectorySeparatorChar
    }
    foreach ($r in $Rows) {
        if (-not (Test-Path -LiteralPath $r.源))      { $err += "源不存在: $($r.源)" }
        if ($seen.ContainsKey($r.新路径))             { $err += "目标重复: $($r.新路径)" } else { $seen[$r.新路径] = $true }
        if (Test-Path -LiteralPath $r.新路径)         { $err += "目标已存在: $($r.新路径)" }
        if ($r.新路径.Length -ge $maxLen)             { $err += "路径超 $maxLen 字符 ($($r.新路径.Length)): $($r.新路径)" }
        if (-not $r.新路径.StartsWith($rootPrefix))   { $err += "目标越界: $($r.新路径)" }
        if ([string]::IsNullOrWhiteSpace($r.新路径))  { $err += "新路径为空: $($r.源)" }
    }
    $err
}

# ============================ 执行 ============================
function Invoke-IntakePlan($Rows, [scriptblock]$OnProgress) {
    Sync-EngineState | Out-Null
    if ($OnProgress) { $script:ProgressCb = $OnProgress }
    $err = Test-IntakePlan $Rows
    if ($err) { return @{ Ok = $false; Errors = $err; Moved = 0; Undo = $null } }

    $done = New-Object System.Collections.ArrayList
    $fail = @()
    $total = @($Rows).Count
    $i = 0
    foreach ($r in $Rows) {
        $i++
        Report-Progress "move" $i $total "移动 $(Split-Path $r.源 -Leaf)"
        try {
            $p = Split-Path $r.新路径 -Parent
            if (-not (Test-Path -LiteralPath $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null }
            Move-Item -LiteralPath $r.源 -Destination $r.新路径
            [void]$done.Add($r)
        } catch { $fail += "$($r.源) -> $($r.新路径) :: $($_.Exception.Message)" }
    }

    $undo = $null
    if ($done.Count -gt 0) {
        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        $u = @('# 撤销本次入库（自动生成）', '$n=0; $e=0')
        for ($i = $done.Count - 1; $i -ge 0; $i--) {
            $o  = $done[$i].源     -replace "'", "''"
            $nn = $done[$i].新路径 -replace "'", "''"
            $u += ("`$p = Split-Path '{0}' -Parent; if (-not (Test-Path -LiteralPath `$p)) {{ New-Item -ItemType Directory -Path `$p -Force | Out-Null }}" -f $o)
            $u += ("try {{ Move-Item -LiteralPath '{0}' -Destination '{1}' -ErrorAction Stop; `$n++ }} catch {{ `$e++; Write-Warning `$_.Exception.Message }}" -f $nn, $o)
        }
        $u += 'Write-Output "撤销完成: 成功 $n 项, 失败 $e 项"'
        $undo = Join-Path $script:Tools "undo-入库-$stamp.ps1"
        [System.IO.File]::WriteAllLines($undo, $u, (New-Object System.Text.UTF8Encoding($true)))
    }

    Clear-EmptyInboxDirs
    @{ Ok = ($fail.Count -eq 0); Errors = $fail; Moved = $done.Count; Undo = $undo }
}

function Clear-EmptyInboxDirs {
    Sync-EngineState | Out-Null
    if (-not (Test-Path -LiteralPath $script:Inbox)) { return }
    for ($p = 1; $p -le 6; $p++) {
        foreach ($d in @(Get-ChildItem -LiteralPath $script:Inbox -Recurse -Directory -Force -ErrorAction SilentlyContinue |
                         Sort-Object { $_.FullName.Length } -Descending)) {
            if (-not (Get-ChildItem -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue)) {
                Remove-Item -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue
            }
        }
    }
    Initialize-IntakeDirs
}

# ============================ Plex ============================
<#
  Plex token 的位置是平台相关的：
    Windows —— 注册表 HKCU:\Software\Plex, Inc.\Plex Media Server（不是 Preferences.xml！）
    Linux   —— Preferences.xml 的 PlexOnlineToken 属性
  token 只在内存里用，不落盘、不打日志。
#>
function Get-PlexPrefsPath {
    $cfg = Get-IntakeConfig
    if ($cfg.PlexPrefsPath) { return $cfg.PlexPrefsPath }
    if ($script:PlatIsMac) {
        return Join-Path $HOME "Library/Application Support/Plex Media Server/Preferences.xml"
    }
    "/var/lib/plexmediaserver/Library/Application Support/Plex Media Server/Preferences.xml"
}

function Get-PlexToken {
    if ($script:PlatIsWin) {
        try { return (Get-ItemProperty -Path "HKCU:\Software\Plex, Inc.\Plex Media Server" -Name PlexOnlineToken -ErrorAction Stop).PlexOnlineToken }
        catch { return $null }
    }
    $p = Get-PlexPrefsPath
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    try {
        $xml = [xml]([System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8))
        $v = $xml.Preferences.PlexOnlineToken
        if ($v) { return $v }
        $null
    } catch { $null }
}

function Get-PlexBaseUrl {
    $u = (Get-IntakeConfig).PlexBaseUrl
    if (-not $u) { $u = "http://127.0.0.1:32400" }
    $u.TrimEnd('/')
}

<#
  必须自己按 UTF-8 解码原始字节。
  PowerShell 5.1 的 Invoke-RestMethod 在响应头没写 charset 时会按 Latin-1 解码，
  Plex 返回的中文标题会变成乱码（電 -> U+00E9 U+009B U+00BB）。
#>
function Invoke-PlexJson([string]$Path, [string]$Method = "Get") {
    $t = Get-PlexToken; if (-not $t) { return $null }
    $h = @{ "X-Plex-Token" = $t; Accept = "application/json" }
    try {
        $wr = Invoke-WebRequest -Uri "$(Get-PlexBaseUrl)$Path" -Method $Method -Headers $h -TimeoutSec 90 -UseBasicParsing
        $bytes = if ($wr.RawContentStream) { $wr.RawContentStream.ToArray() } else { [byte[]]@() }
        if ($bytes.Length -eq 0) { return $true }
        $txt = [System.Text.Encoding]::UTF8.GetString($bytes)
        if ([string]::IsNullOrWhiteSpace($txt)) { return $true }
        return ($txt | ConvertFrom-Json)
    } catch { return $null }
}

function Get-PlexSections {
    $r = Invoke-PlexJson "/library/sections"
    if (-not $r) { return @() }
    @($r.MediaContainer.Directory)
}

function Start-PlexScan {
    if (-not (Get-PlexToken)) { return "无法读取 Plex token" }
    $msg = @()
    foreach ($s in Get-PlexSections) {
        if (Invoke-PlexJson "/library/sections/$($s.key)/refresh") { $msg += "已触发扫描: $($s.title)" }
        else { $msg += "扫描失败: $($s.title)" }
    }
    $msg -join "`r`n"
}

# 未匹配条目（走 Plex API，不读数据库）
function Get-PlexUnmatched {
    if (-not (Get-PlexToken)) { return @() }
    $out = @()
    foreach ($s in Get-PlexSections) {
        $type = if ($s.type -eq "show") { 2 } elseif ($s.type -eq "movie") { 1 } else { continue }
        $r = Invoke-PlexJson "/library/sections/$($s.key)/all?type=$type"
        if (-not $r) { continue }
        foreach ($m in @($r.MediaContainer.Metadata)) {
            if ($m.guid -notlike "plex://*") {
                $out += [PSCustomObject]@{
                    选中 = $true; 库 = $s.title; id = $m.ratingKey
                    标题 = $m.title; 年份 = $m.year; 当前guid = $m.guid
                    建议 = ""; 建议guid = ""; 候选数 = 0
                }
            }
        }
    }
    $out
}

function Resolve-PlexMatch($Item) {
    $r = Invoke-PlexJson "/library/metadata/$($Item.id)/matches"
    if (-not $r) { $Item.建议 = "<查询失败>"; return $Item }
    $c = @($r.MediaContainer.SearchResult)
    if ($c.Count -gt 0 -and $c[0]) {
        $Item.建议     = "$($c[0].name) ($($c[0].year))"
        $Item.建议guid = $c[0].guid
        $Item.候选数   = $c.Count
    } else { $Item.建议 = "<无候选>" }
    $Item
}

function Set-PlexMatch($Item) {
    if (-not (Get-PlexToken) -or -not $Item.建议guid) { return $false }
    $name = ($Item.建议 -replace '\s*\(\d{4}\)\s*$', '')
    $p = "/library/metadata/$($Item.id)/match?guid=$([uri]::EscapeDataString($Item.建议guid))&name=$([uri]::EscapeDataString($name))"
    [bool](Invoke-PlexJson $p "Put")
}

function Set-PlexLibraryLanguage([string]$Lang = "zh-CN") {
    if (-not (Get-PlexToken)) { return "无法读取 Plex token" }
    $msg = @()
    foreach ($s in Get-PlexSections) {
        $p = "/library/sections/$($s.key)?agent=$([uri]::EscapeDataString($s.agent))&language=$Lang"
        if (Invoke-PlexJson $p "Put") { $msg += "$($s.title) -> $Lang" } else { $msg += "$($s.title) 失败" }
    }
    $msg -join "`r`n"
}