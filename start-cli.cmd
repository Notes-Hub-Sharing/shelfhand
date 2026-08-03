@echo off
rem shelfhand —— 双击启动命令行菜单界面（Windows）
rem Copyright (C) 2026 Notes-Hub-Sharing. GPL-3.0，详见 LICENSE
rem
rem 这个界面本来就是终端界面，所以保留控制台窗口（不像 start-gui.vbs 那样隐藏）。
rem 用 Windows 自带的 PowerShell 5.1 即可，不需要装 PowerShell 7。
rem
rem 本文件存为「不带 BOM 的 UTF-8」并在开头 chcp 65001：
rem   带 BOM 的话 BOM 字节会被拼到第一条命令上，@echo off 直接失效。
chcp 65001 >nul 2>nul
setlocal
rem %~dp0 = 本文件所在目录（带尾反斜杠）。靠它推导仓库根，不写死路径。
set "REPO=%~dp0"

if not exist "%REPO%src\intake-cli.ps1" (
  echo 找不到 "%REPO%src\intake-cli.ps1"
  echo 请把这个启动器留在仓库根目录里。
  pause
  exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%REPO%src\intake-cli.ps1" %*
rem 只在异常退出时停住，正常退出不多按一次回车
if errorlevel 1 pause
