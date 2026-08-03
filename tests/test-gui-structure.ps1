<#
  shelfhand — WinForms 界面结构与布局断言（仅 Windows）
  Copyright (C) 2026 Notes-Hub-Sharing — GPL-3.0，详见 LICENSE
#>
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
. (Join-Path $repo "src/intake-core.ps1")

if (-not $script:PlatIsWin) { Write-Output "跳过：WinForms 界面仅 Windows 可测"; exit 0 }

$global:Fails = 0
function A([string]$d, $c, [string]$x) {
    if ($c) { Write-Output "  PASS  $d" } else { Write-Output "  FAIL  $d   $x"; $global:Fails++ }
}

# 用沙箱配置，绝不碰用户真实配置
$sand = Join-Path ([IO.Path]::GetTempPath()) ("pmi-gui-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
$root = Join-Path $sand "Media"
New-Item -ItemType Directory -Path $root -Force | Out-Null
$cfgP = Join-Path $sand "config.json"
$cfg = Get-DefaultConfig; $cfg.MediaRoot = $root
$cfg | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $cfgP -Encoding UTF8
$env:SHELFHAND_CONFIG = $cfgP

# 载入界面但不进消息循环
$src = [System.IO.File]::ReadAllText((Join-Path $repo "src/intake-gui.ps1"), [System.Text.Encoding]::UTF8)
$src = $src -replace '\[void\]\$form\.ShowDialog\(\)', '$form.Show(); [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 700; [Windows.Forms.Application]::DoEvents()'
$src = $src.Replace('. (Join-Path $here "intake-core.ps1")', ". `"$(Join-Path $repo 'src/intake-core.ps1')`"")
$tmpGui = Join-Path $sand "_gui.ps1"
[System.IO.File]::WriteAllText($tmpGui, $src, (New-Object System.Text.UTF8Encoding($true)))
. $tmpGui

Write-Output "===== 页签 ====="
A "5 个页签" ($tabs.TabPages.Count -eq 5) "实际 $($tabs.TabPages.Count)"
$names = ($tabs.TabPages | ForEach-Object { $_.Text }) -join ','
A "页签名: 入库,修匹配,撤销,设置,关于" ($names -eq '入库,修匹配,撤销,设置,关于') "实际 $names"

Write-Output ""
Write-Output "===== 首次运行引导 ====="
# 沙箱里 MediaRoot 指向存在的目录，所以算已配置，应停在「入库」页
A "已配置时停在入库页" ($tabs.SelectedTab.Text -eq '入库') "实际 $($tabs.SelectedTab.Text)"
A "标题里带媒体库路径" ($form.Text -like "*$root*") "实际 $($form.Text)"

Write-Output ""
Write-Output "===== 设置页控件 ====="
foreach ($pair in @(@('媒体库根目录', $txtRoot), @('TMDB key', $txtKey), @('动画库名', $txtAnime),
                    @('剧集库名', $txtTv), @('电影库名', $txtMovie), @('投放区名', $txtInbox),
                    @('电影分类', $txtCats), @('Plex 地址', $txtPlex))) {
    A "$($pair[0]) 输入框存在" ($null -ne $pair[1])
}
A "保存按钮存在" ($btnSave.Text -eq '保存设置')
A "浏览按钮存在" ($btnPick.Text -eq '浏览…')
A "去申请 key 按钮存在" ($btnGetKey.Text -eq '去申请')
A "设置已按配置回填 MediaRoot" ($txtRoot.Text -eq $root) "实际 $($txtRoot.Text)"
A "设置已回填库名" ($txtAnime.Text -eq '动画' -and $txtTv.Text -eq '剧' -and $txtMovie.Text -eq '电影') "$($txtAnime.Text)/$($txtTv.Text)/$($txtMovie.Text)"
A "设置已回填分类（逗号分隔）" ($txtCats.Text -like '*动画电影*' -and $txtCats.Text -like '*香港电影*') "实际 $($txtCats.Text)"
A "配置存放处显示为 DataDir" ($lblData.Text -eq (Get-DataDir)) "实际 $($lblData.Text)"

Write-Output ""
Write-Output "===== 关于页（TMDB 署名是合规硬要求）====="
A "关于页有内容" ($about.Text.Length -gt 200) "长度 $($about.Text.Length)"
A "含 TMDB 署名原文" ($about.Text.Contains("is not endorsed, certified, or otherwise approved by TMDB")) ""
A "含 GPL 声明" ($about.Text.Contains("GNU General Public License")) ""
A "含仓库地址" ($about.Text.Contains($script:AppRepo)) ""
A "含无担保声明" ($about.Text.Contains("ABSOLUTELY NO WARRANTY")) ""

Write-Output ""
Write-Output "===== 入库页原有控件仍在（回归）====="
A "入库表格 6 列" ($grid.Columns.Count -eq 6) "实际 $($grid.Columns.Count)"
A "修匹配表格 5 列" ($grid2.Columns.Count -eq 5) "实际 $($grid2.Columns.Count)"
A "候选是下拉框" ($cmbCand -is [Windows.Forms.ComboBox]) "$($cmbCand.GetType().Name)"
A "下拉框为 DropDownList" ($cmbCand.DropDownStyle -eq 'DropDownList') ""
A "三个操作按钮都在" ($btnOpenTmdb -and $btnOpenSrc -and $btnApplyCand)
A "手动指定输入框在" ($txtManual -and $btnUseManual)
A "撤销列表在" ($null -ne $lstUndo)

Write-Output ""
Write-Output "===== 窄窗口按钮不被切（1080 最小宽度）====="
$form.Size = New-Object Drawing.Size(1080, 800)
try { $split.SplitterDistance = [int]($split.Width * 0.58); $split.Panel1MinSize = 360; $split.Panel2MinSize = 420 } catch { }
$form.PerformLayout(); [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 300; [Windows.Forms.Application]::DoEvents()
foreach ($pair in @(@('TMDB页面', $btnOpenTmdb), @('源文件位置', $btnOpenSrc), @('套用候选', $btnApplyCand))) {
    A "1080px：$($pair[0]) 未被切" ($pair[1].Right -le $btnRow.ClientSize.Width) "Right=$($pair[1].Right) > $($btnRow.ClientSize.Width)"
    A "1080px：$($pair[0]) 宽度可点" ($pair[1].Width -gt 60) "W=$($pair[1].Width)"
}

$form.Close(); $form.Dispose()
Remove-Item -LiteralPath $sand -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item Env:\SHELFHAND_CONFIG -ErrorAction SilentlyContinue

Write-Output ""
if ($global:Fails -eq 0) { Write-Output "全部通过" } else { Write-Output "!! $($global:Fails) 条失败" }
exit $(if ($global:Fails -eq 0) { 0 } else { 1 })
