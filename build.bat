@echo off
REM ===========================================================================
REM  Configure + build the ULP firmware with CMake and Ninja.
REM
REM  Usage (all arguments are forwarded to build.ps1):
REM      build.bat
REM      build.bat -Chip esp32p4 -HwVersion 3
REM      build.bat -Clean
REM      build.bat -Target clean
REM ===========================================================================
setlocal

where pwsh >nul 2>&1
if not errorlevel 1 (
    set "PSH=pwsh"
) else (
    set "PSH=powershell"
)

"%PSH%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0build.ps1" %*
exit /b %errorlevel%
