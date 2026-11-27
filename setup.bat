@echo off
REM ===========================================================================
REM  Check (and optionally install) the tools required to build this project.
REM
REM      setup.bat                  only report what is missing
REM      setup.bat -Install         download missing tools into .tools\
REM      setup.bat -Install -SkipToolchain
REM      setup.bat -ToolchainRoot D:\tools\riscv32-esp-elf
REM
REM  All arguments are forwarded to tools\setup_deps.ps1.
REM ===========================================================================
setlocal

where pwsh >nul 2>&1
if not errorlevel 1 (
    set "PSH=pwsh"
) else (
    set "PSH=powershell"
)

"%PSH%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\setup_deps.ps1" %*
exit /b %errorlevel%
