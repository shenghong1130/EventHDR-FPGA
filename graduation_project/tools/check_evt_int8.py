import os, numpy as np
ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
G = os.path.join(ROOT, "out_golden_real")
for w in ["frame_w0", "frame1_w0", "frame_w6"]:
    q = os.path.join(G, w, "event_int8_hwc.bin")
    if not os.path.exists(q): print(f"  [miss] {w}"); continue
    e = np.frombuffer(open(q,"rb").read(), dtype=np.int8)
    nz = int((e != 0).sum()); tot = e.size
    print(f"  [{w}] event_int8 非零 {nz:,}/{tot:,} ({100*nz/tot:.2f}%)  最大 {int(e.max())}  最小 {int(e.min())}  |e|=127 的 {int((np.abs(e.astype(np.int16))==127).sum()):,}")
