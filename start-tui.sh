#!/bin/sh
# shelfhand —— 启动全屏终端界面（Terminal.Gui，Linux / macOS）
# Copyright (C) 2026 Notes-Hub-Sharing. GPL-3.0，详见 LICENSE
#
# 需要 PowerShell 7，首次运行会自动把 Terminal.Gui 依赖下到 lib/。
# 适合 SSH 到 NAS 上用。

REPO="$(cd "$(dirname "$0")" && pwd)"

PWSH=""
for c in pwsh "$HOME/.local/bin/pwsh" "$HOME/.local/pwsh/pwsh" \
         /usr/bin/pwsh /opt/microsoft/powershell/7/pwsh \
         /usr/local/bin/pwsh /opt/homebrew/bin/pwsh /usr/local/microsoft/powershell/7/pwsh; do
    if command -v "$c" >/dev/null 2>&1; then PWSH="$c"; break; fi
done

if [ -z "$PWSH" ]; then
    echo "找不到 pwsh（PowerShell 7）。" >&2
    echo "装好后重试，安装方式见 README.zh-CN.md。" >&2
    exit 1
fi

if [ ! -f "$REPO/lib/Terminal.Gui.dll" ]; then
    echo "缺少 Terminal.Gui 依赖，正在下载到 lib/ …"
    if ! "$PWSH" -NoProfile -File "$REPO/assets/get-terminal-gui.ps1"; then
        echo "依赖下载失败。可以先用 ./start-web.sh 或 ./start-cli.sh。" >&2
        exit 1
    fi
fi

exec "$PWSH" -NoProfile -File "$REPO/src/intake-tui.ps1" "$@"
