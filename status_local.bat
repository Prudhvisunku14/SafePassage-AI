@echo off
rem Health of every SafePassage service.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0start_local.ps1" -Action status %*
set CODE=%ERRORLEVEL%
rem Keep the window open after a failure when the file was double-clicked.
if not %CODE%==0 (echo %cmdcmdline% | findstr /i /c:"%~nx0" >nul && pause)
exit /b %CODE%
