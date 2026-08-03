#!/bin/sh
# shelfhand —— 启动网页界面（Linux / macOS）
# Copyright (C) 2026 Notes-Hub-Sharing. GPL-3.0，详见 LICENSE
#
# 默认只监听 127.0.0.1，关掉网页后服务会自己退出。
# 想让别的设备访问、并且常驻，自己加参数：
#     ./start-web.sh -Bind 0.0.0.0 -Persist
# 注意本程序没有任何认证机制，只在可信网络里这么做。

# 用脚本自身位置推导仓库根，不写死路径
REPO="$(cd "$(dirname "$0")" && pwd)"

# 不假设 PATH 上有 pwsh —— 免 root 安装常落在 ~/.local 之类的地方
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

exec "$PWSH" -NoProfile -File "$REPO/src/intake-web.ps1" "$@"
