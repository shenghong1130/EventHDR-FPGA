import numpy as np
m = np.arange(0, 2300, dtype=np.uint64)      # m = sum+4 的取值范围
tgt = m // 9
hits = []
for S in range(8, 26):
    for M in range((1 << S) // 9 - 4, (1 << S) // 9 + 5):
        if M <= 0: continue
        if np.array_equal((m * M) >> S, tgt):
            hits.append((S, M, M.bit_length()))
print("  精确 magic（(m*M)>>S == m//9, m∈[0,2299]）候选：")
for S, M, b in hits[:6]:
    print(f"    S={S:2d}  M={M}  (乘 {b} bit)  → 需要 {b}+12 位乘法器")
print("  候选数 =", len(hits))
print()
print("  推荐（最小乘法器）：", min(hits, key=lambda h: h[2]) if hits else "无")
