import os, struct
D = r"D:\1.Project\3DGS\DVS_camera\data"
for f in [r"frame\dvs_events.bin", r"frame1\dvs_events.bin"]:
    p = os.path.join(D, f)
    if not os.path.exists(p):
        print(f"  [miss] {f}"); continue
    b = open(p, "rb").read()
    n = len(b)//16
    # 记录布局猜测：先按 (ts:u32? u64?) 试
    ts32 = struct.unpack_from("<%dI" % n, b, 0)          # 每 16B 首个 u32
    ts64 = [struct.unpack_from("<Q", b, i*16)[0] for i in range(n)]
    inc32 = sum(1 for i in range(1, n) if ts32[i] >= ts32[i-1])
    inc64 = sum(1 for i in range(1, n) if ts64[i] >= ts64[i-1])
    print(f"  {f}: {len(b)} B = {n} 条 (16B)  span={(ts64[-1]-ts64[0])/1000:.2f} ms (若 u64 µs)")
    print(f"     单调性 u32 首字: {inc32}/{n-1}  ·  u64 首字: {inc64}/{n-1}")
    print(f"     首3条: {[b[i*16:i*16+16].hex() for i in range(3)]}")
