import os, struct
ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
p = os.path.join(ROOT,"out_golden_real","frame1_w0","voxel_q12_hwc.bin")
b = open(p,"rb").read()
print(f"  {os.path.basename(p)}: {len(b)} B  前16字节 = {b[:16].hex()}")
nz = next((i for i,x in enumerate(b) if x), None)
print(f"  首个非零偏移 = {nz}   该处前后 16B = {b[max(0,nz-4):nz+12].hex() if nz is not None else '-'}")
import glob
t = os.path.join(ROOT,"msim","ff_frame1_w0.log")
if os.path.exists(t):
    d = [l for l in open(t,encoding="utf-8",errors="ignore").read().splitlines() if "cmp]" in l]
    print("  本次比对前 3 条:", [x.strip()[:60] for x in d[:3]])
