@echo off
REM ===== AI-SG01-P / STM32F103C8T6-DeepSleepMode 一键编译 =====
REM 用法:
REM   build.cmd            编译（增量）
REM   build.cmd clean      全量重编
REM
REM 产物: Objects\Ai-SG01-P.elf / .hex / .bin / .map
setlocal
cd /d "%~dp0"

set CLEANARG=
if /i "%1"=="clean" set CLEANARG=-Clean

set PS=powershell
where pwsh >nul 2>nul && set PS=pwsh

echo.
echo == Building STM32F103C8T6-DeepSleepMode %CLEANARG% ==
"%PS%" -NoProfile -ExecutionPolicy Bypass -File ".\gcc\build.ps1" %CLEANARG%
if errorlevel 1 (
  echo.
  echo ** BUILD FAILED **
  exit /b 1
)

echo.
echo ** BUILD OK -^> Objects\Ai-SG01-P.hex **
endlocal