<#
  shelfhand — 跑全部测试
  Copyright (C) 2026 Notes-Hub-Sharing — GPL-3.0，详见 LICENSE

  按平台自动跳过不适用的项：
    全平台   test-config / test-platform / test-scan-gaps / test-cli / test-web
    仅 Win   test-gui-structure（WinForms）
    需 PS7   test-tui（还需先跑 assets/get-terminal-gui.ps1）

  引擎类测试都对 TMDB 打桩，不需要 API key。
  用法：
      Windows:  powershell -File tests/run-all.ps1
      Linux:    pwsh tests/run-all.ps1
#>
$ErrorActionPreference = "Continue"
$repo = Split-Path -Parent $PSScriptRoot
. (Join-Path $repo "src/intake-core.ps1")

$shell = if ($script:PlatIsWin) { "powershell" } else { Join-Path $PSHOME "pwsh" }
$suites = @(
    @{ name = "test-config";        desc = "配置外置 / 跨平台 / 进度回调 / JSON 序列化" }
    @{ name = "test-platform";      desc = "平台差异：中文路径、大小写、文件锁、Plex token 来源" }
    @{ name = "test-scan-gaps";     desc = "扫描漏检 / 候选缺失 / 外部 ID 桥接" }
    @{ name = "test-cli";           desc = "CLI 非交互路径" }
    @{ name = "test-web";           desc = "网页界面 HTTP 接口" }
    @{ name = "test-web-lifecycle"; desc = "网页服务生命周期：单实例 / 心跳 / 关页面自动退出（约 90 秒）" }
    @{ name = "test-setup";         desc = "setup.ps1：快捷方式默认不建、逐个勾选、只删自己建的" }
    @{ name = "test-gui-structure"; desc = "WinForms 界面结构与布局（仅 Windows）" }
    @{ name = "test-tui";           desc = "Terminal.Gui 构建（需 PS7 + lib/）" }
)

Write-Host ""
Write-Host "shelfhand 测试" -ForegroundColor Cyan
Write-Host "  平台 $(if ($script:PlatIsWin) { 'Windows' } elseif ($script:PlatIsMac) { 'macOS' } else { 'Linux' })   PowerShell $($PSVersionTable.PSVersion)"
Write-Host "  解释器 $shell"
Write-Host ""

$results = @()
foreach ($s in $suites) {
    $path = Join-Path $PSScriptRoot "$($s.name).ps1"
    if (-not (Test-Path -LiteralPath $path)) {
        $results += @{ name = $s.name; status = "缺失"; pass = 0; fail = 0 }
        continue
    }
    Write-Host ("=" * 74) -ForegroundColor DarkGray
    Write-Host "  $($s.name)  —  $($s.desc)" -ForegroundColor Cyan
    Write-Host ("=" * 74) -ForegroundColor DarkGray
    $out = & $shell -NoProfile -File $path 2>&1 | Out-String
    Write-Host $out
    $pass = ([regex]::Matches($out, '(?m)^\s*PASS\s')).Count
    $fail = ([regex]::Matches($out, '(?m)^\s*FAIL\s')).Count
    $status = if ($out -match '跳过：') { "跳过" } elseif ($fail -gt 0) { "失败" } elseif ($pass -gt 0) { "通过" } else { "无断言" }
    $results += @{ name = $s.name; status = $status; pass = $pass; fail = $fail }
}

Write-Host ("=" * 74) -ForegroundColor DarkGray
Write-Host "  汇总" -ForegroundColor Cyan
Write-Host ("=" * 74) -ForegroundColor DarkGray
$totalPass = 0; $totalFail = 0
foreach ($r in $results) {
    $color = switch ($r.status) { "通过" { "Green" } "失败" { "Red" } "跳过" { "DarkGray" } default { "Yellow" } }
    Write-Host ("  {0,-20} {1,-6} 通过 {2,3}  失败 {3,3}" -f $r.name, $r.status, $r.pass, $r.fail) -ForegroundColor $color
    $totalPass += $r.pass; $totalFail += $r.fail
}
Write-Host ""
Write-Host ("  合计：通过 {0}，失败 {1}" -f $totalPass, $totalFail) -ForegroundColor $(if ($totalFail -eq 0) { "Green" } else { "Red" })
Write-Host ""
exit $(if ($totalFail -eq 0) { 0 } else { 1 })
