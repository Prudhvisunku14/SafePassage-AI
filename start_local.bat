@echo off
rem Starts SafePassage at http://localhost:3000. See README.md.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0start_local.ps1" %*
set CODE=%ERRORLEVEL%
rem Keep the window open after a failure when the file was double-clicked.
if not %CODE%==0 (echo %cmdcmdline% | findstr /i /c:"%~nx0" >nul && pause)
exit /b %CODE%
