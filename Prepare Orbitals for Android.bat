@echo off
rem Prepares your own copy of Orbitals for the native Android app. Nothing is uploaded.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0pipeline\android_native.ps1" %*
echo.
pause
