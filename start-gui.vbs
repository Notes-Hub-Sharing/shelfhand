' shelfhand -- double-click to start the WinForms GUI (Windows only).
' Copyright (C) 2026 Notes-Hub-Sharing. GPL-3.0 -- see LICENSE.
' Chinese docs: README.zh-CN.md
'
' Why a .vbs and not a .cmd or a .lnk:
'   powershell.exe is a console-subsystem binary, so Windows allocates a console
'   for it before any PowerShell code runs. "-WindowStyle Hidden" does not help on
'   Windows 11: once the default terminal is handed off to Windows Terminal,
'   PowerShell hides the OpenConsole dummy window while the real WindowsTerminal
'   window stays visible for the whole life of the script.
'   wscript.exe is a GUI-subsystem host, so no console is ever created.
'
' This file is deliberately ASCII-only. A .vbs has no "chcp" equivalent and
' wscript reads it in the system ANSI codepage, so non-ASCII strings would be
' mojibake on any machine whose codepage differs from the author's.
Option Explicit

Dim fso, shell, repo, ps1
Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")

' Derive the repo root from this script's own location -- no hard-coded paths,
' so the repository can be moved or cloned anywhere and this still works.
repo = fso.GetParentFolderName(WScript.ScriptFullName)
ps1 = repo & "\src\intake-gui.ps1"

If Not fso.FileExists(ps1) Then
    MsgBox "Cannot find:" & vbCrLf & ps1 & vbCrLf & vbCrLf & _
           "Keep this launcher in the repository root directory.", _
           16, "shelfhand"
    WScript.Quit 1
End If

' -STA is required by WinForms. 0 = hidden window, False = do not wait.
shell.Run "powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File """ & ps1 & """", 0, False
