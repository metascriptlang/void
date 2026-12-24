# One windowed run on the desk: starts the program, lets it warm up, then reads its CPU time over the window that follows and stops it.
# usage: cpuPair.ps1 <round> <arm> <warm seconds> <seconds> <log> <exe> [args...]
$round, $arm, $warm, $seconds, $log, $exe, $rest = $args
$start = @{ FilePath = $exe; PassThru = $true; RedirectStandardOutput = $log; RedirectStandardError = "$log.err" }
if ($rest) { $start.ArgumentList = $rest }
$p = Start-Process @start
$null = $p.Handle
Start-Sleep -Seconds ([int]$warm)
$p.Refresh(); $before = $p.TotalProcessorTime; $clock = [Diagnostics.Stopwatch]::StartNew()
Start-Sleep -Seconds ([int]$seconds)
if ($p.HasExited) { "RESULT $round $arm EXITED $($p.ExitCode)"; exit 1 }
$p.Refresh(); $cpu = ($p.TotalProcessorTime - $before).TotalMilliseconds; $wall = $clock.Elapsed.TotalMilliseconds
$peak = [math]::Round($p.PeakWorkingSet64 / 1MB)
$voidExitsItself = -not $rest
if (-not ($voidExitsItself -and $p.WaitForExit(8000))) { Stop-Process -Id $p.Id -Force; $p.WaitForExit() }
if (Select-String -Quiet -SimpleMatch 'text in it draws nothing' $log) { "RESULT $round $arm NO TEXT DRAWN, its font did not load"; exit 1 }
$frames = Get-Content $log, "$log.err" | Select-String 'frame_time *: *[0-9.eE+-]*ms \(avg ([0-9.eE+-]*)ms\)' |
	ForEach-Object { [double]$_.Matches[0].Groups[1].Value } | Select-Object -Skip ([int]$warm) | Sort-Object
if (-not $frames) { "RESULT $round $arm NO frame_time lines"; exit 1 }
$frame = @($frames)[[int][math]::Floor(@($frames).Count / 2)]
"RESULT $round $arm wall_ms {0:F3} cpu_ms {1:F3} peak_mb {2} lines {3}" -f $frame, ($cpu / $wall * $frame), $peak, @($frames).Count
