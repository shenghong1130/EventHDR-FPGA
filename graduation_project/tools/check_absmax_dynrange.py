import os, numpy as np
ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
G = os.path.join(ROOT, "out_golden_real")
for w in ["frame_w0", "frame1_w0"]:
    v = np.frombuffer(open(os.path.join(G,w,"voxel_q12_hwc.bin"),"rb").read(), dtype=np.int32)
    a = np.abs(v.astype(np.int64)); nz = a[a>0]
    M = int(a.max())
    print(f"  [{w}] M(全局最大)={M:,}  非零体素={nz.size:,}")
    for p in [50, 90, 99, 99.9]:
        q = int(np.percentile(nz, p))
        print(f"        p{p:<5}= {q:>10,}  ⇒ 用它当 M 时，中位体素量化值 = {int(round(127*np.median(nz)/max(q,1)))}")
    # 若 M 取 p99.9：估算 event_int8 非零比例
    q999 = np.percentile(nz, 99.9)
    e = np.clip(np.round(127*nz/q999), -128, 127).astype(np.int16)
    print(f"        用 p99.9 当 M ⇒ 非零占比 {100*(e!=0).mean():.1f}%（现在 0.00%）")
