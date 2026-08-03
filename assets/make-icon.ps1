<#
  shelfhand — 生成应用图标
  Copyright (C) 2026 Notes-Hub-Sharing — GPL-3.0，详见 LICENSE

  图标已随仓库提供，一般不需要重跑。想改配色/字形时再跑：
      pwsh ./assets/make-icon.ps1              生成全部四个变体
      pwsh ./assets/make-icon.ps1 -Only web    只生成网页那个

  四个变体属于同一家族（深海军蓝圆角卡 + 白色「影」+ 底部进度条），
  只靠**进度条颜色**和**右上小角标**区分 —— 差别刻意做得小，
  让它们在开始菜单里一眼能看出是同一个程序的不同界面。

  需要 System.Drawing（Windows 自带；Linux 上需 libgdiplus）。
  每个变体同时输出 .ico（Windows 快捷方式用）和 .png（Linux .desktop 用）。
#>
[CmdletBinding()]
param(
    # 只生成指定变体：base / gui / web / tui。省略则全部生成。
    [ValidateSet("base", "gui", "web", "tui")]
    [string[]]$Only
)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

<#
  变体定义。
    accent —— 底部进度条颜色（R,G,B）
    badge  —— 右上角标形状：none / window / globe / prompt / chevron

  四个界面的 accent **必须各不相同**：角标在 24px 以下不画（那个尺寸只会糊成
  一个点），而开始菜单搜索结果正是 16px —— 那时候只剩进度条颜色能区分。
  icon.ico 是通用图标（文档/仓库用），不给任何快捷方式用，所以允许和 gui 同色。
#>
$variants = @(
    @{ name = "icon";     accent = @(106, 200, 118); badge = "none";    desc = "通用（文档、仓库标识）" }
    @{ name = "icon-gui"; accent = @(106, 200, 118); badge = "window";  desc = "图形界面 WinForms —— 翡翠绿" }
    @{ name = "icon-web"; accent = @(  1, 180, 228); badge = "globe";   desc = "网页界面 —— 蓝" }
    @{ name = "icon-tui"; accent = @(224, 169,  74); badge = "prompt";  desc = "终端图形界面 —— 琥珀" }
    @{ name = "icon-cli"; accent = @(150, 168, 200); badge = "chevron"; desc = "命令行界面 —— 石板灰蓝" }
)

# 画一张图，返回 Bitmap（调用方负责 Dispose）。
# 注意：全部用显式 int 变量，不取 Rectangle.X 之类的属性（PowerShell 里容易被当成数组展开）；
# 每个可能有返回值的调用都 [void]，否则会污染函数返回值。
function New-IconBitmap([int]$size, [int[]]$Accent, [string]$Badge) {
    $bmp = New-Object System.Drawing.Bitmap($size, $size, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb))
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit

    [int]$pad = [Math]::Max(1, [int]($size * 0.06))
    [int]$x0 = $pad
    [int]$y0 = $pad
    [int]$w  = $size - 2 * $pad
    [int]$h  = $size - 2 * $pad
    [int]$x1 = $x0 + $w
    [int]$y1 = $y0 + $h
    [int]$rad = [Math]::Max(2, [int]($size * 0.18))

    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    [void]$path.AddArc($x0, $y0, $rad, $rad, 180, 90)
    [void]$path.AddArc($x1 - $rad, $y0, $rad, $rad, 270, 90)
    [void]$path.AddArc($x1 - $rad, $y1 - $rad, $rad, $rad, 0, 90)
    [void]$path.AddArc($x0, $y1 - $rad, $rad, $rad, 90, 90)
    [void]$path.CloseFigure()

    $gradRect = New-Object System.Drawing.Rectangle($x0, $y0, $w, $h)
    $brush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
        $gradRect,
        [System.Drawing.Color]::FromArgb(255, 32, 48, 84),
        [System.Drawing.Color]::FromArgb(255, 12, 20, 38),
        60.0)
    [void]$g.FillPath($brush, $path)

    # 两侧胶片齿孔（尺寸太小就不画，免得糊成一团）
    if ($size -ge 32) {
        $holeB = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 236, 240, 248))
        [int]$hw = [Math]::Max(1, [int]($size * 0.072))
        [int]$hh = [Math]::Max(1, [int]($size * 0.052))
        [int]$lx = $x0 + [int]($size * 0.032)
        [int]$rx = $x1 - [int]($size * 0.032) - $hw
        for ($k = 0; $k -lt 4; $k++) {
            [int]$hy = $y0 + [int]($size * (0.13 + $k * 0.205))
            [void]$g.FillRectangle($holeB, $lx, $hy, $hw, $hh)
            [void]$g.FillRectangle($holeB, $rx, $hy, $hw, $hh)
        }
        $holeB.Dispose()
    }

    # 中间「影」字
    [single]$fs = [single]($size * 0.46)
    $font = New-Object System.Drawing.Font("Microsoft YaHei", $fs, ([System.Drawing.FontStyle]::Bold), ([System.Drawing.GraphicsUnit]::Pixel))
    $sf = New-Object System.Drawing.StringFormat
    $sf.Alignment = [System.Drawing.StringAlignment]::Center
    $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
    $txtRect = New-Object System.Drawing.RectangleF([single]$x0, [single]($y0 - $size * 0.03), [single]$w, [single]$h)
    $white = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)
    [void]$g.DrawString([string]([char]0x5F71), $font, $white, $txtRect, $sf)

    # 底部进度条，暗示「入库」；颜色是变体之间的主要区别
    $bar = New-Object System.Drawing.SolidBrush(
        [System.Drawing.Color]::FromArgb(255, $Accent[0], $Accent[1], $Accent[2]))
    [int]$bw2 = [int]($w * 0.5)
    [int]$bh2 = [Math]::Max(1, [int]($size * 0.055))
    [int]$bx = $x0 + [int](($w - $bw2) / 2)
    [int]$by = $y1 - [int]($size * 0.15)
    [void]$g.FillRectangle($bar, $bx, $by, $bw2, $bh2)

    <#
      右上角标。16px 下画了只会糊成一个点，所以 24px 以下直接跳过 ——
      那个尺寸靠进度条颜色区分就够了。
    #>
    if ($Badge -ne "none" -and $size -ge 24) {
        $accCol = [System.Drawing.Color]::FromArgb(255, $Accent[0], $Accent[1], $Accent[2])
        $bp = New-Object System.Drawing.Pen($accCol, [single][Math]::Max(1.0, $size * 0.028))
        $bb = New-Object System.Drawing.SolidBrush($accCol)
        # 角标区域：右上角一个正方形
        [int]$bs = [int]($size * 0.24)
        [int]$bxx = $x1 - $bs - [int]($size * 0.085)
        [int]$byy = $y0 + [int]($size * 0.085)

        switch ($Badge) {
            "window" {
                # 一个带标题栏的小窗口轮廓
                [void]$g.DrawRectangle($bp, $bxx, $byy, $bs, [int]($bs * 0.78))
                [void]$g.FillRectangle($bb, $bxx, $byy, $bs, [Math]::Max(1, [int]($bs * 0.22)))
            }
            "globe" {
                # 圆 + 一条经线 + 一条赤道
                [void]$g.DrawEllipse($bp, $bxx, $byy, $bs, $bs)
                [void]$g.DrawLine($bp, $bxx, $byy + [int]($bs / 2), $bxx + $bs, $byy + [int]($bs / 2))
                [void]$g.DrawEllipse($bp, $bxx + [int]($bs * 0.3), $byy, [int]($bs * 0.4), $bs)
            }
            "prompt" {
                # 终端提示符 ">_"
                [void]$g.DrawLine($bp, $bxx, $byy + [int]($bs * 0.18), $bxx + [int]($bs * 0.4), $byy + [int]($bs * 0.45))
                [void]$g.DrawLine($bp, $bxx + [int]($bs * 0.4), $byy + [int]($bs * 0.45), $bxx, $byy + [int]($bs * 0.72))
                [void]$g.FillRectangle($bb, $bxx + [int]($bs * 0.5), $byy + [int]($bs * 0.66),
                                       [int]($bs * 0.45), [Math]::Max(1, [int]($size * 0.028)))
            }
            "chevron" {
                # 光秃秃一个 ">"，比 prompt 少一根下划线 —— CLI 比 TUI 更朴素
                [void]$g.DrawLine($bp, $bxx + [int]($bs * 0.1), $byy + [int]($bs * 0.2), $bxx + [int]($bs * 0.55), $byy + [int]($bs * 0.5))
                [void]$g.DrawLine($bp, $bxx + [int]($bs * 0.55), $byy + [int]($bs * 0.5), $bxx + [int]($bs * 0.1), $byy + [int]($bs * 0.8))
            }
        }
        $bp.Dispose(); $bb.Dispose()
    }

    $font.Dispose(); $white.Dispose(); $bar.Dispose(); $brush.Dispose(); $path.Dispose(); $g.Dispose()
    $bmp
}

function ConvertTo-PngBytes([System.Drawing.Bitmap]$Bmp) {
    $ms = New-Object System.IO.MemoryStream
    $Bmp.Save($ms, ([System.Drawing.Imaging.ImageFormat]::Png))
    $bytes = $ms.ToArray()
    $ms.Dispose()
    # 逗号强制单个对象返回，避免被展开
    ,$bytes
}

<#
  把位图序列化成 ICO 的 DIB 帧：BITMAPINFOHEADER + 自下而上的 BGRA + AND 掩码。

  为什么不能全用 PNG 帧：
  Windows 资源管理器 / 快捷方式从 Vista 起就认 PNG 帧，但 .NET Framework 的
  System.Drawing.Icon **认不了** —— 从全 PNG 帧的 .ico 构造出来的 HICON 是坏的，
  DrawIcon 和 ToBitmap 画出来都是彩色噪点（实测）。
  WinForms 的 Form.Icon 走的正是这条路，所以标题栏/任务栏会显示一片噪点，
  比不设图标还糟。
  因此小尺寸（≤64）用 DIB 帧，128/256 留 PNG（那两个尺寸只有 shell 会用，
  且 DIB 会让文件大好几倍）。
#>
function ConvertTo-IcoDib([System.Drawing.Bitmap]$Bmp) {
    $w = $Bmp.Width; $h = $Bmp.Height
    # LockBits 一次拷出来，比逐点 GetPixel 快几个数量级
    $rect = New-Object System.Drawing.Rectangle(0, 0, $w, $h)
    $data = $Bmp.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly,
                          [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $srcStride = $data.Stride
    $buf = New-Object 'byte[]' ($srcStride * $h)
    [System.Runtime.InteropServices.Marshal]::Copy($data.Scan0, $buf, 0, $buf.Length)
    $Bmp.UnlockBits($data)

    $ms = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($ms)
    # BITMAPINFOHEADER。高度写 2*h：XOR 位图和 AND 掩码上下叠在一个位图里
    $bw.Write([uint32]40)          # biSize
    $bw.Write([int32]$w)
    $bw.Write([int32]($h * 2))
    $bw.Write([uint16]1)           # biPlanes
    $bw.Write([uint16]32)          # biBitCount
    $bw.Write([uint32]0)           # biCompression = BI_RGB
    $bw.Write([uint32]0)           # biSizeImage（BI_RGB 下可为 0）
    $bw.Write([int32]0); $bw.Write([int32]0)      # 像素/米
    $bw.Write([uint32]0); $bw.Write([uint32]0)    # 调色板

    # XOR 位图：BGRA，行序自下而上
    for ($y = $h - 1; $y -ge 0; $y--) {
        $bw.Write($buf, $y * $srcStride, $w * 4)
    }
    # AND 掩码：1bpp，行补齐到 4 字节，同样自下而上。alpha=0 的位置置 1（全透明）
    [int]$maskStride = [int][Math]::Floor(($w + 31) / 32) * 4
    for ($y = $h - 1; $y -ge 0; $y--) {
        $row = New-Object 'byte[]' $maskStride
        for ($x = 0; $x -lt $w; $x++) {
            # Format32bppArgb 内存里是 B,G,R,A，所以 alpha 在 +3
            if ($buf[$y * $srcStride + $x * 4 + 3] -eq 0) {
                [int]$bi = [int][Math]::Floor($x / 8)
                $row[$bi] = [byte]($row[$bi] -bor (0x80 -shr ($x % 8)))
            }
        }
        $bw.Write($row)
    }
    $bw.Flush()
    $bytes = $ms.ToArray()
    $bw.Dispose(); $ms.Dispose()
    ,$bytes
}

# 手写 ICO 容器。$Frames 是有序数组，每项 @{ size; bytes }
function Write-Ico([string]$Path, [array]$Frames) {
    $out = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($out)
    $bw.Write([uint16]0)                # reserved
    $bw.Write([uint16]1)                # type = icon
    $bw.Write([uint16]$Frames.Count)
    [int]$offset = 6 + 16 * $Frames.Count
    foreach ($f in $Frames) {
        $len = $f.bytes.Length
        $dim = if ($f.size -ge 256) { 0 } else { $f.size }   # 256 在 ICO 里记作 0
        $bw.Write([byte]$dim)
        $bw.Write([byte]$dim)
        $bw.Write([byte]0)              # 调色板数
        $bw.Write([byte]0)              # reserved
        $bw.Write([uint16]1)            # 色彩平面
        $bw.Write([uint16]32)           # 位深
        $bw.Write([uint32]$len)
        $bw.Write([uint32]$offset)
        $offset += $len
    }
    foreach ($f in $Frames) { $bw.Write($f.bytes) }
    $bw.Flush()
    [System.IO.File]::WriteAllBytes($Path, $out.ToArray())
    $bw.Dispose(); $out.Dispose()
}

$sizes = @(16, 32, 48, 64, 128, 256)
# ≤ 这个尺寸的帧用 DIB（System.Drawing/WinForms 只认 DIB），更大的用 PNG 省体积
$dibMax = 64
$todo = if ($Only) {
    @($variants | Where-Object { $Only -contains ($_.name -replace '^icon-?', '') -or ($Only -contains 'base' -and $_.name -eq 'icon') })
} else { $variants }

foreach ($v in $todo) {
    ""
    "== $($v.name)  （$($v.desc)） =="
    $frames = @()
    $png256 = $null
    foreach ($s in $sizes) {
        $bm = New-IconBitmap $s $v.accent $v.badge
        if ($s -le $dibMax) {
            $frames += ,@{ size = $s; bytes = (ConvertTo-IcoDib $bm); kind = "DIB" }
        } else {
            $frames += ,@{ size = $s; bytes = (ConvertTo-PngBytes $bm); kind = "PNG" }
        }
        if ($s -eq 256) { $png256 = ConvertTo-PngBytes $bm }
        $bm.Dispose()
    }
    "  帧: $(($frames | ForEach-Object { "$($_.size)/$($_.kind)" }) -join ' ')"

    $icoPath = Join-Path $PSScriptRoot "$($v.name).ico"
    Write-Ico $icoPath $frames
    $fi = Get-Item -LiteralPath $icoPath

    <#
      回读验证不能只 New-Object Icon 了就算完 —— 帧是坏的它也不报错。
      判据是「画出来对不对」：把 32px 帧用 DrawIcon 画一遍
      （标题栏/任务栏走的正是 DrawIconEx 这条路），再和直接画出来的位图
      逐像素比。帧格式不对时会渲成彩色噪点，平均误差会非常大。
    #>
    $ico = New-Object System.Drawing.Icon($icoPath, 32, 32)
    $probe = New-Object System.Drawing.Bitmap(32, 32)
    $pg = [System.Drawing.Graphics]::FromImage($probe)
    $pg.Clear([System.Drawing.Color]::White)
    $pg.DrawIcon($ico, (New-Object System.Drawing.Rectangle(0, 0, 32, 32)))
    $pg.Dispose(); $ico.Dispose()

    # 参照：同样合成到白底上，才和 DrawIcon 的结果可比
    $refBm = New-IconBitmap 32 $v.accent $v.badge
    $refFlat = New-Object System.Drawing.Bitmap(32, 32)
    $rg = [System.Drawing.Graphics]::FromImage($refFlat)
    $rg.Clear([System.Drawing.Color]::White)
    $rg.DrawImage($refBm, 0, 0, 32, 32)
    $rg.Dispose(); $refBm.Dispose()

    [double]$sum = 0
    for ($yy = 0; $yy -lt 32; $yy++) {
        for ($xx = 0; $xx -lt 32; $xx++) {
            $a = $probe.GetPixel($xx, $yy); $b = $refFlat.GetPixel($xx, $yy)
            $sum += [Math]::Abs($a.R - $b.R) + [Math]::Abs($a.G - $b.G) + [Math]::Abs($a.B - $b.B)
        }
    }
    $mad = [math]::Round($sum / (32 * 32 * 3), 2)
    $probe.Dispose(); $refFlat.Dispose()
    # 正常在 1 以内（只有抗锯齿的舍入差）；渲成噪点时会到 60 以上
    $verdict = if ($mad -le 5) { "OK" } else { "!! 渲染不对（平均误差 $mad，帧格式可能有问题）" }
    "  $($v.name).ico  $([math]::Round($fi.Length/1KB,1)) KB  DrawIcon 平均误差 $mad → $verdict"

    # 256 那帧同时存成 .png，给 Linux 的 .desktop 用
    $pngPath = Join-Path $PSScriptRoot "$($v.name).png"
    [System.IO.File]::WriteAllBytes($pngPath, $png256)
    "  $($v.name).png  $([math]::Round((Get-Item -LiteralPath $pngPath).Length/1KB,1)) KB"
}
""
"完成。$(@($todo).Count) 个变体。"
