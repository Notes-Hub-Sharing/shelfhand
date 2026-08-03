<#
  shelfhand — 获取 Terminal.Gui 依赖（供 intake-tui.ps1 使用）
  Copyright (C) 2026 Notes-Hub-Sharing — GPL-3.0，详见 LICENSE

  为什么不把 DLL 直接提交进仓库：
  仓库保持纯源码，二进制由使用者按需拉取。Terminal.Gui 与其依赖都是 MIT，
  再分发本身没问题，但源码仓库里塞 3MB 二进制没必要，也不便于审计和升级。

  下载到 <仓库>/lib/（已在 .gitignore 里）。删掉 lib/ 即等于卸载。

  用法：  pwsh ./assets/get-terminal-gui.ps1
#>
[CmdletBinding()]
param(
    [string]$TerminalGuiVersion = "1.19.0",   # v1：API 稳定、从 PowerShell 里好驱动。v2 改动很大
    [string]$NStackVersion      = "1.1.1",
    [switch]$Force
)
$ErrorActionPreference = "Stop"

$repo = Split-Path -Parent $PSScriptRoot
$lib  = Join-Path $repo "lib"
New-Item -ItemType Directory -Path $lib -Force | Out-Null

# Terminal.Gui 只在 PowerShell 7+ 下用（Linux/macOS 的 TUI 场景）。
# 选 net8.0 优先，退回 netstandard2.0。
$tfmPreference = @("net8.0", "net6.0", "netstandard2.0")

Add-Type -AssemblyName System.IO.Compression.FileSystem

# $DllName 单独给：NuGet 包 ID 和里面的 DLL 名不一定一致
# （NStack.Core 包里装的是 NStack.dll）
function Get-NupkgDll([string]$Id, [string]$Version, [string[]]$Tfms, [string]$OutDir, [string]$DllName) {
    if (-not $DllName) { $DllName = $Id }
    $idLower = $Id.ToLowerInvariant()
    $dest = Join-Path $OutDir "$DllName.dll"
    if ((Test-Path -LiteralPath $dest) -and -not $Force) {
        Write-Host "  已存在，跳过: $DllName.dll" -ForegroundColor DarkGray
        return
    }
    $url = "https://api.nuget.org/v3-flatcontainer/$idLower/$Version/$idLower.$Version.nupkg"
    $tmp = Join-Path ([IO.Path]::GetTempPath()) "$idLower.$Version.nupkg"
    Write-Host "  下载 $Id $Version …"
    Invoke-WebRequest -Uri $url -OutFile $tmp -TimeoutSec 180
    $zip = [System.IO.Compression.ZipFile]::OpenRead($tmp)
    try {
        $entry = $null
        foreach ($tfm in $Tfms) {
            $entry = $zip.Entries | Where-Object { $_.FullName -eq "lib/$tfm/$DllName.dll" } | Select-Object -First 1
            if ($entry) { Write-Host "    取 lib/$tfm/$DllName.dll" -ForegroundColor DarkGray; break }
        }
        if (-not $entry) { throw "$Id 包里找不到 $DllName.dll（试过 $($Tfms -join ', ')）" }
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dest, $true)
    } finally { $zip.Dispose(); Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
}

Write-Host ""
Write-Host "获取 TUI 依赖到 $lib" -ForegroundColor Cyan
Get-NupkgDll "Terminal.Gui" $TerminalGuiVersion $tfmPreference $lib
Get-NupkgDll "NStack.Core"  $NStackVersion      @("netstandard2.0")        $lib  "NStack"
# System.Management 在 .NET 8 的 Windows 上已内置；Linux 上 Terminal.Gui 用不到它，
# 真缺的时候 Add-Type 会报错，这里不预先拉，避免多下一个用不上的包。

Write-Host ""
Write-Host "完成。已获取：" -ForegroundColor Green
Get-ChildItem -LiteralPath $lib -Filter *.dll | ForEach-Object {
    "  {0,-24} {1,6:N0} KB" -f $_.Name, ($_.Length / 1KB)
}
Write-Host ""
Write-Host "许可提示：Terminal.Gui 与 NStack 均为 MIT 许可，版权归其各自作者。" -ForegroundColor DarkGray
Write-Host "现在可以跑：pwsh ./src/intake-tui.ps1" -ForegroundColor DarkGray
