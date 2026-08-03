@echo off
rem shelfhand —— 双击启动全屏终端界面（Terminal.Gui）
rem Copyright (C) 2026 Notes-Hub-Sharing. GPL-3.0，详见 LICENSE
rem
rem 这个界面需要 PowerShell 7（Terminal.Gui 走 .NET Core 目标，5.1 不在支持范围），
rem 而且要先跑一次 assets\get-terminal-gui.ps1 把 DLL 下到 lib\。
rem 保留控制台窗口 —— 它本身就是终端界面。
rem
rem 本文件存为「不带 BOM 的 UTF-8」，理由见 start-cli.cmd。
chcp 65001 >nul 2>nul
setlocal
set "REPO=%~dp0"

if not exist "%REPO%src\intake-tui.ps1" (
  echo 找不到 "%REPO%src\intake-tui.ps1"
  echo 请把这个启动器留在仓库根目录里。
  pause
  exit /b 1
)

rem 不假设 PATH 上有 pwsh，常见安装位置也找一遍
set "PWSH="
where pwsh.exe >nul 2>nul && set "PWSH=pwsh.exe"
if not defined PWSH if exist "%ProgramFiles%\PowerShell\7\pwsh.exe" set "PWSH=%ProgramFiles%\PowerShell\7\pwsh.exe"
if not defined PWSH if exist "%LOCALAPPDATA%\Microsoft\WindowsApps\pwsh.exe" set "PWSH=%LOCALAPPDATA%\Microsoft\WindowsApps\pwsh.exe"

if not defined PWSH (
  echo 终端图形界面需要 PowerShell 7，但没找到 pwsh.exe。
  echo.
  echo   安装：winget install --id Microsoft.PowerShell
  echo   或者改用 start-gui.vbs（图形界面）/ start-web.vbs（网页）/ start-cli.cmd（命令行）
  echo.
  pause
  exit /b 1
)

if not exist "%REPO%lib\Terminal.Gui.dll" (
  echo 缺少 Terminal.Gui 依赖，正在下载到 lib\ …
  "%PWSH%" -NoProfile -ExecutionPolicy Bypass -File "%REPO%assets\get-terminal-gui.ps1"
  if errorlevel 1 (
    echo 依赖下载失败。可以先用 start-web.vbs 或 start-cli.cmd。
    pause
    exit /b 1
  )
)

"%PWSH%" -NoProfile -ExecutionPolicy Bypass -File "%REPO%src\intake-tui.ps1" %*
if errorlevel 1 pause
