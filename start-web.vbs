' shelfhand -- double-click to start the web UI (Windows).
' Copyright (C) 2026 Notes-Hub-Sharing. GPL-3.0 -- see LICENSE.
' Chinese docs: README.zh-CN.md
'
' Starts the local web server with no console window and opens your browser.
' See start-gui.vbs for why this is a .vbs (console-subsystem / Windows Terminal).
'
' Closing the web page stops the server automatically (the page sends a
' heartbeat; the server exits once no page has been alive for a grace period).
' For a long-running server, run src\intake-web.ps1 -Persist yourself instead.
'
' Starting this twice is harmless: the second run notices the existing instance
' and just opens the page again.
'
' ASCII-only on purpose -- see the note in start-gui.vbs.
Option Explicit

Dim fso, shell, repo, ps1
Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")

repo = fso.GetParentFolderName(WScript.ScriptFullName)
ps1 = repo & "\src\intake-web.ps1"

If Not fso.FileExists(ps1) Then
    MsgBox "Cannot find:" & vbCrLf & ps1 & vbCrLf & vbCrLf & _
           "Keep this launcher in the repository root directory.", _
           16, "shelfhand"
    WScript.Quit 1
End If

' 0 = hidden window, False = do not wait for it to finish.
shell.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -File """ & ps1 & """", 0, False
