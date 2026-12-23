@echo off
rem Sprites and the button grid beside Bevy, the order turned each round. usage: s1u1.cmd <rounds> <seconds>
setlocal
cd /d %USERPROFILE%\work\void2d-x1
set BEVY_ASSET_ROOT=%USERPROFILE%\bevy-2bdd
set BENCH_IMAGE=%USERPROFILE%\bevy-2bdd\assets\branding\icon.png
set /a BENCH_SECONDS=%2 + 4
for /l %%r in (1,1,%1) do call :round %%r %2
exit /b 0
:round
set /a odd=%1 %% 2
if %odd%==1 (call :void %1 %2 & call :bevy %1 %2) else (call :bevy %1 %2 & call :void %1 %2)
exit /b 0
:void
set ARGS=
set BENCH_COUNT=10000
call :one %1 %2 void-sprites10k benchSpritesMoving.exe
set BENCH_COUNT=100000
call :one %1 %2 void-sprites100k benchSpritesMoving.exe
set BENCH_MODE=static
call :one %1 %2 void-uiStatic benchUiGrid.exe
set BENCH_MODE=touch
call :one %1 %2 void-uiTouch benchUiGrid.exe
exit /b 0
:bevy
set ARGS=--benchmark --waves 1 --per-wave 10000 --ordered-z
call :one %1 %2 bevy-sprites10k bevymark.exe
set ARGS=--benchmark --waves 1 --per-wave 100000 --ordered-z
call :one %1 %2 bevy-sprites100k bevymark.exe
set ARGS=--no-borders --image-freq 0
call :one %1 %2 bevy-ui many_buttons.exe
exit /b 0
:one
powershell -NoProfile -ExecutionPolicy Bypass -File cpuPair.ps1 %1 %3 3 %2 out\%3-%1.log %4 %ARGS%
exit /b 0
