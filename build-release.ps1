<#
  shelfhand — 生成各平台发布包

  Copyright (C) 2026 Notes-Hub-Sharing
  本程序是自由软件，依据 GNU GPL v3 或更新版本授权，不附带任何担保。详见 LICENSE。
  This program is free software under the GNU GPL v3 or later.
  It comes with ABSOLUTELY NO WARRANTY. See LICENSE.

  ------------------------------------------------------------------
  产物（放在 dist/）：
      shelfhand-<版本>-windows.zip           .vbs / .cmd 启动器，CRLF
      shelfhand-<版本>-linux-macos.tar.gz    .sh 启动器，LF，**带执行位**
      SHA256SUMS.txt

  Linux 和 macOS 合成一个包：内容本来就一字不差（`.sh` 里探测 pwsh 时把
  两边的常见安装位置都找了），分成两个只会得到两个校验和相同的文件，
  反而让人怀疑是不是搞错了。

  只有启动器按平台区分，其余内容两个包完全一致 —— 少一个「漏文件」的坑。

  为什么自己写 tar 头部而不用 tar.exe：
  Windows 文件系统没有执行位，系统自带的 tar.exe（bsdtar）打出来的 .sh
  是 0644，Linux 上 `./start-web.sh` 直接 permission denied。
  自己写 ustar 头部才能把 0755 钉进包里。
  ------------------------------------------------------------------

  用法：
      pwsh ./build-release.ps1                       两个包都出
      pwsh ./build-release.ps1 -Platform unix
      pwsh ./build-release.ps1 -OutDir D:\out -Clean
#>
[CmdletBinding()]
param(
    [ValidateSet("windows", "unix")]
    [string[]]$Platform = @("windows", "unix"),
    [string]$OutDir,
    # 版本号默认从 src/intake-core.ps1 读（那是唯一定义处），一般不用传
    [string]$Version,
    # 打包前清空输出目录
    [switch]$Clean,
    # 只出源码包，不生成单文件的 .exe / .sh
    [switch]$NoSingleFile
)
$ErrorActionPreference = "Stop"

$repo = $PSScriptRoot
if (-not $OutDir) { $OutDir = Join-Path $repo "dist" }

# 版本号只有一个来源：引擎。dot-source 它没有副作用（全是变量和函数定义）
. (Join-Path $repo "src/intake-core.ps1")
if (-not $Version) { $Version = $script:AppVersion }
$name = $script:AppName
if (-not $Version) { throw "读不到版本号，检查 src/intake-core.ps1 里的 AppVersion" }

function Line { Write-Host ("  " + ("-" * 66)) -ForegroundColor DarkGray }
function Ok([string]$m)  { Write-Host "  $m" -ForegroundColor Green }
function Dim([string]$m) { Write-Host "  $m" -ForegroundColor DarkGray }

# ============================ 内容清单 ============================
<#
  三个平台共享的部分。目录整个收进去，个别文件单列。
  刻意不收：
    .git* / dist / lib      —— 仓库管理与本机产物
    assets/make-icon.ps1    —— 开发用（图标已随包提供，使用者不需要重新生成）
    build-release.ps1       —— 就是本脚本
#>
# ⚠ PowerShell 没有八进制字面量：写 0644 会被当成十进制 644（= 八进制 1204），
#   打出来的包目录权限是 d-wxrw--wt，属主连读权限都没有，Linux 上 ls 都进不去。
#   必须显式按 8 进制转换。
$MODE_FILE = [Convert]::ToInt32('644', 8)
$MODE_EXEC = [Convert]::ToInt32('755', 8)

$commonDirs  = @("src", "web", "docs", "tests")
$commonFiles = @("README.md", "README.zh-CN.md", "LICENSE", "config.example.json", "setup.ps1")
# assets 单独处理：图标全收，但排除开发脚本
$assetsExclude = @("make-icon.ps1")

# 启动器按平台分。0755 的那些要带执行位。
$launchers = @{
    windows = @(
        @{ f = "start-gui.vbs"; mode = $MODE_FILE }
        @{ f = "start-web.vbs"; mode = $MODE_FILE }
        @{ f = "start-tui.cmd"; mode = $MODE_FILE }
        @{ f = "start-cli.cmd"; mode = $MODE_FILE }
    )
    unix = @(
        @{ f = "start-web.sh"; mode = $MODE_EXEC }
        @{ f = "start-cli.sh"; mode = $MODE_EXEC }
        @{ f = "start-tui.sh"; mode = $MODE_EXEC }
    )
}

# 返回 @( @{ rel = 包内相对路径; src = 源文件全路径; mode = 八进制权限 } )
function Get-Payload([string]$Plat) {
    $items = New-Object System.Collections.ArrayList
    function Add-One($rel, $src, $mode) {
        [void]$items.Add(@{ rel = ($rel -replace '\\', '/'); src = $src; mode = $mode })
    }
    foreach ($d in $commonDirs) {
        $root = Join-Path $repo $d
        if (-not (Test-Path -LiteralPath $root)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $root -Recurse -File)) {
            Add-One $f.FullName.Substring($repo.Length).TrimStart('\', '/') $f.FullName $MODE_FILE
        }
    }
    foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $repo "assets") -File)) {
        if ($assetsExclude -contains $f.Name) { continue }
        # get-terminal-gui.ps1 是运行时按需拉 TUI 依赖用的，必须收
        Add-One "assets/$($f.Name)" $f.FullName $MODE_FILE
    }
    foreach ($f in $commonFiles) {
        $p = Join-Path $repo $f
        if (Test-Path -LiteralPath $p) { Add-One $f $p $MODE_FILE }
    }
    foreach ($l in $launchers[$Plat]) {
        $p = Join-Path $repo $l.f
        if (-not (Test-Path -LiteralPath $p)) { throw "缺启动器 $($l.f)" }
        Add-One $l.f $p $l.mode
    }
    @($items)
}

# ============================ zip ============================
function New-Zip([string]$Path, [array]$Payload, [string]$Prefix) {
    Add-Type -AssemblyName System.IO.Compression | Out-Null
    Add-Type -AssemblyName System.IO.Compression.FileSystem | Out-Null
    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }
    $fs = [System.IO.File]::Open($Path, 'CreateNew')
    $zip = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($it in $Payload) {
            # zip 内部一律用正斜杠
            $entry = $zip.CreateEntry("$Prefix/$($it.rel)", [System.IO.Compression.CompressionLevel]::Optimal)
            $es = $entry.Open()
            $bytes = [System.IO.File]::ReadAllBytes($it.src)
            $es.Write($bytes, 0, $bytes.Length)
            $es.Dispose()
        }
    } finally { $zip.Dispose(); $fs.Dispose() }
}

# ============================ tar.gz ============================
<#
  手写 ustar 头部。512 字节，字段全是 NUL 结尾的八进制。
  校验和的算法有个坑：算的时候 chksum 那 8 个字节必须当成空格，
  算完再把结果写回去。
#>
function Write-TarHeader($Stream, [string]$Name, [int]$Mode, [long]$Size, [datetime]$MTime, [char]$TypeFlag) {
    $h = New-Object byte[] 512
    function Put([string]$s, [int]$off, [int]$len) {
        $b = [System.Text.Encoding]::ASCII.GetBytes($s)
        if ($b.Length -gt $len) { throw "字段超长（$len）：$s" }
        [Array]::Copy($b, 0, $h, $off, $b.Length)
    }
    # 八进制字段：宽度 len-1 位、左补 0，末尾留一个 NUL
    function PutOct([long]$v, [int]$off, [int]$len) {
        Put ([Convert]::ToString($v, 8).PadLeft($len - 1, '0')) $off ($len - 1)
    }
    if ([System.Text.Encoding]::UTF8.GetByteCount($Name) -gt 100) { throw "路径超过 100 字节，需要 prefix 字段：$Name" }
    Put $Name 0 100
    PutOct $Mode 100 8
    PutOct 0 108 8                      # uid
    PutOct 0 116 8                      # gid
    PutOct $Size 124 12
    PutOct ([long][Math]::Floor(($MTime.ToUniversalTime() - [datetime]'1970-01-01').TotalSeconds)) 136 12
    # 先把 chksum 位置填成空格
    for ($i = 148; $i -lt 156; $i++) { $h[$i] = 0x20 }
    $h[156] = [byte][char]$TypeFlag
    Put "ustar" 257 6
    $h[263] = [byte][char]'0'; $h[264] = [byte][char]'0'   # version "00"
    Put "root" 265 32                   # uname
    Put "root" 297 32                   # gname
    [int]$sum = 0
    foreach ($b in $h) { $sum += $b }
    Put ([Convert]::ToString($sum, 8).PadLeft(6, '0')) 148 6
    $h[154] = 0; $h[155] = 0x20
    $Stream.Write($h, 0, 512)
}

function New-TarGz([string]$Path, [array]$Payload, [string]$Prefix) {
    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }
    $out = [System.IO.File]::Open($Path, 'CreateNew')
    $gz = New-Object System.IO.Compression.GZipStream($out, [System.IO.Compression.CompressionLevel]::Optimal)
    try {
        $now = Get-Date
        # 目录条目（typeflag '5'）—— 不是必须，但解出来的属主/权限更整齐
        $dirs = @($Payload | ForEach-Object {
            $p = Split-Path $_.rel -Parent
            while ($p) { $p -replace '\\', '/'; $p = Split-Path $p -Parent }
        } | Sort-Object -Unique)
        Write-TarHeader $gz "$Prefix/" $MODE_EXEC 0 $now '5'
        foreach ($d in $dirs) { Write-TarHeader $gz "$Prefix/$d/" $MODE_EXEC 0 $now '5' }

        foreach ($it in $Payload) {
            $bytes = [System.IO.File]::ReadAllBytes($it.src)
            Write-TarHeader $gz "$Prefix/$($it.rel)" $it.mode $bytes.Length $now '0'
            $gz.Write($bytes, 0, $bytes.Length)
            # 内容要补齐到 512 的整数倍
            $pad = (512 - ($bytes.Length % 512)) % 512
            if ($pad -gt 0) { $gz.Write((New-Object byte[] $pad), 0, $pad) }
        }
        # 结尾两个全零块
        $zero = New-Object byte[] 1024
        $gz.Write($zero, 0, 1024)
    } finally { $gz.Dispose(); $out.Dispose() }
}

# ============================ 单文件：Windows .exe ============================
<#
  这**不是**编译出来的原生二进制 —— PowerShell 脚本做不到那件事。
  它是自解压壳：assets/launcher.cs 编译成 winexe，把 payload zip 作为
  内嵌资源塞进去，首次运行解到 %LOCALAPPDATA%\shelfhand\app-<版本>\。

  用 .NET Framework 自带的 csc.exe 编译，不引入任何第三方构建依赖
  （每台 Windows 都有 C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe）。

  ⚠ 未签名的 exe 会触发 SmartScreen，杀软对自解压壳的启发式误报也更常见。
    所以 exe 是「方便」选项，源码 zip 才是「无摩擦」选项，两个都发。
#>
function Find-Csc {
    foreach ($c in @("$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe",
                     "$env:WINDIR\Microsoft.NET\Framework\v4.0.30319\csc.exe")) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    $null
}

function New-SingleExe([string]$Path, [array]$Payload, [string]$Prefix) {
    $csc = Find-Csc
    if (-not $csc) { throw "找不到 csc.exe（.NET Framework 4 的 C# 编译器），无法生成单文件 exe" }
    $work = Join-Path ([IO.Path]::GetTempPath()) ("shx-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    try {
        # 1. 负载 zip（内容就是完整源码，--extract 能原样取出）
        $zip = Join-Path $work "payload.zip"
        New-Zip $zip $Payload $Prefix

        # 2. 把占位符换成真实名称/版本
        $csSrc = Join-Path $repo "assets/launcher.cs"
        if (-not (Test-Path -LiteralPath $csSrc)) { throw "缺 assets/launcher.cs" }
        $cs = [System.Text.Encoding]::UTF8.GetString([System.IO.File]::ReadAllBytes($csSrc))
        $cs = $cs.Replace('__APPNAME__', $name).Replace('__VERSION__', $Version)
        $csOut = Join-Path $work "launcher.cs"
        # csc 读源码要带 BOM 才能正确认出 UTF-8 里的中文
        [System.IO.File]::WriteAllText($csOut, $cs, (New-Object System.Text.UTF8Encoding($true)))

        # 3. 编译。winexe = 不给自己分配控制台
        $ico = Join-Path $repo "assets/icon-gui.ico"
        $args = @(
            "/nologo", "/target:winexe", "/optimize+", "/platform:anycpu"
            "/out:$Path"
            "/reference:System.dll", "/reference:System.Windows.Forms.dll"
            "/reference:System.IO.Compression.dll", "/reference:System.IO.Compression.FileSystem.dll"
            "/resource:$zip,payload.zip"
        )
        if (Test-Path -LiteralPath $ico) { $args += "/win32icon:$ico" }
        $args += $csOut
        $out = & $csc @args 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $Path)) {
            throw "csc 编译失败：`n$out"
        }
        if ($out.Trim()) { Dim "csc: $($out.Trim())" }
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# ============================ 单文件：Unix .sh ============================
<#
  自解压 shell 脚本：文本头部 + 末尾直接追加 tar.gz 的字节。
  运行时用 `tail -n +N` 从第 N 行起把负载喂给 tar —— makeself 用了二十年的
  老办法，各家 sh/tail 都稳。不用 base64 是为了不引入 GNU/BSD 的
  `-d` vs `-D` 差异，也省下 33% 体积。

  N 必须等于「头部的换行数 + 1」，所以头部末尾一定要有换行。
#>
function New-SingleSh([string]$Path, [array]$Payload, [string]$Prefix) {
    $work = Join-Path ([IO.Path]::GetTempPath()) ("shs-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    try {
        $tgz = Join-Path $work "payload.tar.gz"
        New-TarGz $tgz $Payload $Prefix

        # __SKIP__ 先占位，算出行数后回填
        $header = @'
#!/bin/sh
# shelfhand __VERSION__ —— 单文件自解压启动器（Linux / macOS）
#
# Copyright (C) 2026 Notes-Hub-Sharing
# 本程序是自由软件，依据 GNU GPL v3 或更新版本授权，不附带任何担保。详见包内 LICENSE。
# This program is free software under the GNU GPL v3 or later.
# It comes with ABSOLUTELY NO WARRANTY.
#
# 这不是编译出来的二进制 —— PowerShell 脚本做不到。本文件末尾直接附着一个
# tar.gz，内容就是完整源码；首次运行解到 ${XDG_CACHE_HOME:-~/.cache}/shelfhand/。
# 想取出源码：本文件 --extract [目录]
#
# 依赖 PowerShell 7。装法见解出来的 README.zh-CN.md。
set -eu

APP="__APPNAME__"
VER="__VERSION__"
SKIP=__SKIP__

usage() {
    cat <<EOF
$APP $VER —— 影视资源自动识别与 Plex 规范归位

  直接运行           打开网页界面（默认）
  --cli              命令行菜单界面
  --tui              全屏终端界面
  --extract [目录]   把内含的完整源码解出来，不启动
  --where            显示解压位置
  --version          版本号
  --help             本说明

其余参数原样转交，例如：
  ./$APP.sh -Bind 0.0.0.0 -Persist
EOF
}

CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/$APP"
ROOT="$CACHE/app-$VER/$APP-$VER"

extract_to() {
    _dst="$1"
    mkdir -p "$_dst"
    # tail -n +N 从第 N 行开始把附着的 tar.gz 喂给 tar
    tail -n +$SKIP "$0" | tar -xzf - -C "$_dst"
}

SCRIPT="src/intake-web.ps1"
ARGS=""
while [ $# -gt 0 ]; do
    case "$1" in
        --cli) SCRIPT="src/intake-cli.ps1"; shift ;;
        --tui) SCRIPT="src/intake-tui.ps1"; shift ;;
        --web) SCRIPT="src/intake-web.ps1"; shift ;;
        --help|-h) usage; exit 0 ;;
        --version) echo "$APP $VER"; exit 0 ;;
        --where) echo "$ROOT"; exit 0 ;;
        --extract)
            shift
            _d="${1:-./$APP-$VER-src}"
            extract_to "$_d"
            echo "内含的完整源码已解到：$_d"
            echo "这就是本程序的全部源代码（GPL-3.0）。"
            exit 0 ;;
        *) ARGS="$ARGS $1"; shift ;;
    esac
done

# 首次运行才解压；靠 .ok 标记判断
if [ ! -f "$CACHE/app-$VER/.ok" ]; then
    rm -rf "$CACHE/app-$VER"
    extract_to "$CACHE/app-$VER"
    printf '%s' "$VER" > "$CACHE/app-$VER/.ok"
fi

# 不假设 PATH 上有 pwsh —— 免 root 安装和 Homebrew 的位置都找一遍
PWSH=""
for c in pwsh "$HOME/.local/bin/pwsh" "$HOME/.local/pwsh/pwsh" \
         /usr/bin/pwsh /opt/microsoft/powershell/7/pwsh \
         /usr/local/bin/pwsh /opt/homebrew/bin/pwsh /usr/local/microsoft/powershell/7/pwsh; do
    if command -v "$c" >/dev/null 2>&1; then PWSH="$c"; break; fi
done
if [ -z "$PWSH" ]; then
    echo "找不到 pwsh（PowerShell 7）。装好后重试。" >&2
    echo "安装方式见：$ROOT/README.zh-CN.md" >&2
    exit 1
fi

# shellcheck disable=SC2086
exec "$PWSH" -NoProfile -File "$ROOT/$SCRIPT" $ARGS
exit 0
# ---- 下面是附着的 tar.gz，不要用文本编辑器保存本文件 ----
'@
        $header = $header.Replace('__APPNAME__', $name).Replace('__VERSION__', $Version)
        $header = $header -replace "`r`n", "`n"
        <#
          头部**必须**以换行结尾，否则负载会被粘在最后一行注释的后面，
          tail -n +N 取出来的头一段就是那行注释文本，gzip 直接报
          "stdin: not in gzip format"。
          PowerShell 的 here-string 不含闭合符前的那个换行，所以要自己补。
        #>
        if (-not $header.EndsWith("`n")) { $header += "`n" }
        # 回填 SKIP：头部换行数 + 1 就是负载的起始行号
        $lines = ([regex]::Matches($header, "`n")).Count
        $header = $header.Replace('__SKIP__', [string]($lines + 1))

        $hb = [System.Text.Encoding]::UTF8.GetBytes($header)
        $pb = [System.IO.File]::ReadAllBytes($tgz)
        $fs = [System.IO.File]::Open($Path, 'Create')
        try { $fs.Write($hb, 0, $hb.Length); $fs.Write($pb, 0, $pb.Length) } finally { $fs.Dispose() }
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# ============================ 打包 ============================
Write-Host ""
Write-Host "  $name $Version — 生成发布包" -ForegroundColor Cyan
Line
Dim "仓库  : $repo"
Dim "输出  : $OutDir"
Dim "平台  : $($Platform -join ', ')"

if ($Clean -and (Test-Path -LiteralPath $OutDir)) {
    Get-ChildItem -LiteralPath $OutDir -File | Remove-Item -Force
    Dim "已清空输出目录"
}
if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }

$prefix = "$name-$Version"
$made = @()
foreach ($plat in $Platform) {
    $payload = Get-Payload $plat
    if ($plat -eq "windows") {
        $file = Join-Path $OutDir "$prefix-windows.zip"
        New-Zip $file $payload $prefix
    } else {
        $file = Join-Path $OutDir "$prefix-linux-macos.tar.gz"
        New-TarGz $file $payload $prefix
    }
    $fi = Get-Item -LiteralPath $file
    $exeCount = @($payload | Where-Object { $_.mode -eq $MODE_EXEC }).Count
    Ok ("{0,-38} {1,7:N1} KB   {2} 个文件（{3} 个可执行）" -f $fi.Name, ($fi.Length / 1KB), $payload.Count, $exeCount)
    $made += $fi

    <#
      单文件版。负载刻意比源码包更瘦：去掉 tests/ 和 docs/ ——
      单文件走的是「拿来就用」这条路，要自查或读文档的人下源码包。
      LICENSE 和两份 README 必须留（GPL 要求，也是 --extract 的意义所在）。
    #>
    if (-not $NoSingleFile) {
        $slim = @($payload | Where-Object { $_.rel -notlike "tests/*" -and $_.rel -notlike "docs/*" })
        if ($plat -eq "windows") {
            $one = Join-Path $OutDir "$prefix.exe"
            try {
                New-SingleExe $one $slim $prefix
                $oi = Get-Item -LiteralPath $one
                Ok ("{0,-38} {1,7:N1} KB   单文件（自解压，双击即用）" -f $oi.Name, ($oi.Length / 1KB))
                $made += $oi
            } catch { Write-Host "  跳过单文件 exe：$($_.Exception.Message)" -ForegroundColor Yellow }
        } else {
            $one = Join-Path $OutDir "$prefix.sh"
            New-SingleSh $one $slim $prefix
            $oi = Get-Item -LiteralPath $one
            Ok ("{0,-38} {1,7:N1} KB   单文件（自解压，chmod +x 后运行）" -f $oi.Name, ($oi.Length / 1KB))
            $made += $oi
        }
    }
}

# ============================ 校验和 ============================
$sumFile = Join-Path $OutDir "SHA256SUMS.txt"
$lines = foreach ($f in $made) {
    "{0}  {1}" -f (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLower(), $f.Name
}
[System.IO.File]::WriteAllText($sumFile, (($lines -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))
Line
Dim "校验和: $sumFile"
foreach ($l in $lines) { Dim "  $l" }
Write-Host ""
Dim "校验方式：sha256sum -c SHA256SUMS.txt（Linux） / Get-FileHash（Windows）"
Write-Host ""
