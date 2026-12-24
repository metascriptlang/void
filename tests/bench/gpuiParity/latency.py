# usage: latency.py <log>... ; one line a phase and log: from an edit to the moment the display showed the frame that holds it.
# The log comes from a bench run with VOID_BENCH_LATENCY=1 or GPUI_BENCH_LATENCY=1 under bevyBase/firstPresent.m with
# FP_FRAMES=100000. The frame that holds an edit is the first one the app presented after it. An edit is made at the start
# of a frame callback, so a real key press waits up to one more display frame on either side.
import re, statistics, sys
for path in sys.argv[1:]:
    text = open(path, errors='replace').read()
    if 'text in it draws nothing' in text: print(f'{path} the font did not load, so no text was drawn'); continue
    frames = sorted((float(at), float(shown)) for at, shown in re.findall(r'present k=\d+ .* at=([\d.]+) shown=([\d.]+)', text))
    if not frames: print(f'{path} no frame shown'); continue
    phases = {}
    for phase, at in re.findall(r'EDIT \w+ (\w+) \d+ ([\d.]+)', text): phases.setdefault(phase, []).append(float(at))
    for phase, edits in phases.items():
        waits, periods, shownBefore = [], [], None
        for edit in edits:
            shown = next((s for at, s in frames if at >= edit), None)
            if shown is None: continue
            waits.append((shown - edit) * 1000)
            if shownBefore is not None and shown > shownBefore: periods.append((shown - shownBefore) * 1000)
            shownBefore = shown
        if len(waits) < 10: print(f'{path} {phase}: only {len(waits)} edits shown'); continue
        waits.sort(); period = statistics.median(periods)
        print(f'{path.split("/")[-1]:28} {phase:10} median {statistics.median(waits):6.2f} ms  p95 {waits[int(len(waits) * 0.95)]:6.2f}  frame every {period:5.2f} ms  {len(waits)} edits')
