Option Explicit

Dim shell, fso, root, powershell, scriptPath, command
Set shell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
root = fso.GetParentFolderName(WScript.ScriptFullName)
scriptPath = fso.BuildPath(root, "Sootglass-Studio.ps1")
If Not fso.FileExists(scriptPath) Then
    MsgBox "Sootglass-Studio.ps1 could not be found beside this launcher.", vbCritical, "Sootglass Studio"
    WScript.Quit 1
End If

powershell = shell.ExpandEnvironmentStrings("%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe")
If Not fso.FileExists(powershell) Then powershell = shell.ExpandEnvironmentStrings("%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe")
If Not fso.FileExists(powershell) Then powershell = shell.ExpandEnvironmentStrings("%SystemRoot%\SysWOW64\WindowsPowerShell\v1.0\powershell.exe")
If Not fso.FileExists(powershell) Then
    MsgBox "Windows PowerShell 5.1 could not be found.", vbCritical, "Sootglass Studio"
    WScript.Quit 1
End If

command = Chr(34) & powershell & Chr(34) & " -NoLogo -NoProfile -ExecutionPolicy Bypass -STA -File " & Chr(34) & scriptPath & Chr(34) & " -SgHiddenConsole"
' Window style 7 = show minimized without activating. Style 0 (hidden) looks
' better, but a console app's windows are OWNED by the console window, so a
' hidden console also hides Sootglass's own window - the app then starts
' invisibly. Minimized keeps the black console box off the desktop while the
' Sootglass window stays visible. Style 2 (minimized, no activation) is the
' same idea; 7 additionally avoids stealing the foreground.
shell.Run command, 7, True
