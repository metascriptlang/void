@echo off
rem Editor, terminal and cards, Void then GPUI back to back. usage: t1.cmd <rounds> [phases, comma separated in quotes]
setlocal enabledelayedexpansion
cd /d %USERPROFILE%\work\void2d-x1
if not "%~2"=="" set VOID_BENCH_PHASES=%~2
if not "%~2"=="" set GPUI_BENCH_PHASES=%~2
set gpui=%USERPROFILE%\work\gpui-parity\tests\bench\gpuiParity\gpui\target\release\current_gpui_bench.exe
for /l %%r in (1,1,%1) do for %%c in (editor terminal cards) do (
	set VOID_BENCH_CASE=%%c
	set GPUI_BENCH_CASE=%%c
	voidBench.exe > out\void-%%c-%%r.log 2>&1
	echo void %%c %%r rc=!errorlevel!
	"%gpui%" > out\gpui-%%c-%%r.log 2>&1
	echo gpui %%c %%r rc=!errorlevel!
)
