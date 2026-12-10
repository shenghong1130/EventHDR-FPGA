import os, struct
import numpy as np
D = r"D:\1.Project\3DGS\DVS_camera\data"
for f in [r"frame\dvs_events.bin", r"frame1\dvs_events.bin"]:
    p = os.path.join(D, f); b = open(p,"rb").read(); n = len(b)//16
    a = np.frombuffer(b, dtype=np.uint8).reshape(n,16)
    for off, w in [(8,4), (4,4), (12,4), (0,4)]:
        v = a[:, off:off+w].copy().view(np.uint32).reshape(-1) if w==4 else None
        if v is None: continue
        d = np.diff(v.astype(np.int64))
        mono = int((d >= 0).sum())
        print(f"  {f} off={off}: 单调 {mono}/{n-1}  首={int(v[0])} 末={int(v[-1])}  跨度={(int(v[-1])-int(v[0]))}")
    v8 = a[:,8:12].copy().view(np.uint32).reshape(-1).astype(np.int64)
    print(f"     ↑ off=8 若为 ts(µs)：跨度 {(v8[-1]-v8[0])/1000:.1f} ms，记录数 {n}")
