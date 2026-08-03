#!/bin/sh
# shelfhand —— 启动命令行菜单界面（Linux / macOS）
# Copyright (C) 2026 Notes-Hub-Sharing. GPL-3.0，详见 LICENSE
#
# 零额外依赖，SSH 上去也能用。非交互用法见 README.zh-CN.md：
#     ./start-cli.sh -Scan
#     ./start-cli.sh -Execute -Yes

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

exec "$PWSH" -NoProfile -File "$REPO/src/intake-cli.ps1" "$@"
