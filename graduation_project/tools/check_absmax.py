import os, numpy as np
ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
G = os.path.join(ROOT, "out_golden_real")
for w in ["frame_w0", "frame1_w0", "frame_w6"]:
    p = os.path.join(G, w, "voxel_q12_hwc.bin")
    if not os.path.exists(p):
        print(f"  [miss] {w}"); continue
    v = np.frombuffer(open(p,"rb").read(), dtype=np.int32)      # [600,800,5] HWC 展平
    a = np.abs(v.astype(np.int64))
    M = int(a.max())
    print(f"  [{w}] M={M:,}  ⇒ M/4096 = {M/4096:.1f} 等效事件数")
    top = np.argsort(a.reshape(-1))[-5:][::-1]
    print(f"       Top5 |voxel| = {[int(a.reshape(-1)[i]) for i in top]}")
    print(f"       非零体素 {int((a>0).sum()):,} / {a.size:,} ({100*(a>0).mean():.1f}%)，均值(非零)={a[a>0].mean():.0f}")
    # 分布：超过 M 的 10% 的体素数量
    print(f"       >M/10 的体素 {int((a > M//10).sum()):,} · >M/100 的 {int((a > M//100).sum()):,}")
