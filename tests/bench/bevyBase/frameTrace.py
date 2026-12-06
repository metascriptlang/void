# Reads the TSV frameTrace.m wrote and prints the per-frame breakdown, in ms, as medians over the
# frames after the first SKIP (default 300) and the first few raw frames.
#   python3 frameTrace.py frameTrace.tsv [skip] [raw]
# A frame is the span between two main-thread nextDrawable entries. Columns:
#   period    ND_IN to the next ND_IN (the frame's wall time)
#   nd        nextDrawable's own wait
#   sem       main-thread dispatch_semaphore_wait time in the frame (the frames-in-flight wait)
#   cpu       period - nd - sem: what the main thread spent encoding and updating
#   tcpu      main-thread CPU time (not blocked) in the frame
#   commit    the frame's last commit, after its ND_IN
#   cb        number of command buffers committed in the frame
#   qlat      commit to GPUStart of the frame's last buffer (queue wait: the GPU still busy or the present gate)
#   gpu       GPUEnd - GPUStart of the frame's last buffer
#   idle      GPU idle gap before that buffer (its GPUStart minus the previous buffer's GPUEnd)
#   ahead     the frame's last commit minus the previous frame's last GPUEnd (negative: the CPU
#             committed before the GPU finished the previous frame, so they overlap)
#   pres      the frame's drawable presentedTime minus the previous one (the display's pace)
import sys

def median(v):
    v = sorted(v)
    return v[len(v) // 2] if v else float("nan")

ev = []
for line in open(sys.argv[1]):
    k, t, main, i, a, b, c, d = line.rstrip("\n").split("\t")
    ev.append((k, float(t), int(main), int(i), float(a), float(b), float(c), float(d)))
skip = int(sys.argv[2]) if len(sys.argv) > 2 else 300
raw = int(sys.argv[3]) if len(sys.argv) > 3 else 12
nd_in = [e for e in ev if e[0] == "ND_IN"]
nd_out = [e for e in ev if e[0] == "ND_OUT"]
sems = [e for e in ev if e[0] == "SEM" and e[2] == 1]
commits = {e[3]: e[1] for e in ev if e[0] == "COMMIT"}
cbs = {e[3]: e for e in ev if e[0] == "CB"}
pres = [e[3 + 1] for e in ev if e[0] == "PRESENT"]
rows = []
prev_end = None
prev_pres = None
for i in range(len(nd_in) - 1):
    t0, t1 = nd_in[i][1], nd_in[i + 1][1]
    nd = nd_out[i][1] - t0
    sem = sum(e[4] for e in sems if t0 <= e[1] < t1)
    ser = sorted(s for s, t in commits.items() if t0 <= t < t1)
    ser = [s for s in ser if s in cbs]
    if not ser:
        continue
    last = ser[-1]
    c = cbs[last]
    gs, ge = c[4], c[5]
    idle = (gs - prev_end) if prev_end is not None else float("nan")
    ahead = (commits[last] - prev_end) if prev_end is not None else float("nan")
    p = pres[i] if i < len(pres) else 0
    pp = (p - prev_pres) if (prev_pres and p) else float("nan")
    off = commits[last] - t0
    rows.append(dict(period=t1 - t0, nd=nd, sem=sem, cpu=(t1 - t0) - nd - sem, cb=len(ser), commit=off,
                     tcpu=nd_in[i + 1][4] - nd_in[i][4],
                     qlat=gs - commits[last], gpu=ge - gs, idle=idle, ahead=ahead, pres=pp))
    prev_end = ge
    prev_pres = p or prev_pres
cols = ["period", "nd", "sem", "cpu", "tcpu", "cb", "commit", "qlat", "gpu", "idle", "ahead", "pres"]
body = rows[skip:]
print("frames %d (after skipping %d); ms, median [p10 p90]" % (len(body), skip))
for c in cols:
    v = sorted(r[c] for r in body if r[c] == r[c])
    scale = 1.0 if c == "cb" else 1000.0
    print("  %-7s %8.3f  [%8.3f %8.3f]" % (c, median(v) * scale, v[len(v) // 10] * scale, v[len(v) * 9 // 10] * scale))
print("raw frames from %d:" % skip)
print("  " + " ".join("%7s" % c for c in cols))
for r in body[:raw]:
    print("  " + " ".join("%7.3f" % (r[c] * (1.0 if c == "cb" else 1000.0)) for c in cols))
