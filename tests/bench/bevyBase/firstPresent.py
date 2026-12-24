# usage: firstPresent.py <log>... ; one line a log: the first frame that draws 90% of the steady vertex count, and the first frame shown at all.
import re, statistics, sys
for path in sys.argv[1:]:
    text = open(path, errors='replace').read()
    if 'text in it draws nothing' in text: print(f'{path} the font did not load, so no text was drawn'); continue
    rows = sorted((int(k), float(ms), int(work)) for k, ms, work in re.findall(r'present k=(\d+) ms=([\d.]+) work=(\d+)', text))
    if len(rows) < 40: print(f'{path} only {len(rows)} frames shown'); continue
    steady = statistics.median(w for _, _, w in rows[len(rows) // 2:])
    scene = next(r for r in rows if r[2] >= 0.9 * steady)
    print(f'{path.split("/")[-1]:24} scene {scene[1]:8.1f} ms (frame {scene[0]})  first shown {rows[0][1]:8.1f} ms (frame {rows[0][0]}, {rows[0][2]} of {steady:.0f} vertices)')
