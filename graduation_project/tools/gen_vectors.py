"""生成 RTL 算术核心的测试向量（hex），期望值全部来自 Python 参考模型。

产物（rtl/tb/vectors/）：
  weight.hex : dt(4hex) u_q12(4hex)                     —— q12_weight 精确路径
  quant.hex  : v(8hex) m(8hex) legacy(1) q(2hex)        —— quant_core（两种舍入）
  sat.hex    : a(8hex) b(8hex) sum(8hex) sat(1)         —— sat_add32

用法: python tools/gen_vectors.py
"""
from __future__ import annotations

import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "model"))
import preprocess_ref as ref  # noqa: E402

T_US = 10000
OUT_DIR = os.path.join(HERE, "..", "rtl", "tb", "vectors")


def weight_vectors(n_rand: int = 2000, seed: int = 1):
    rng = np.random.default_rng(seed)
    dts = list(range(0, T_US + 1, 2500))                      # 0/2500/5000/7500/10000
    dts += [1, 2499, 2501, 4999, 5001, 7499, 7501, 9999, T_US - 1]
    dts += [int(v) for v in rng.integers(0, T_US + 1, n_rand)]
    lines = []
    for dt in dts:
        u = int(ref.rint_div_half_even(np.int64(dt) * np.int64(16384), T_US))
        lines.append(f"{dt:04x} {u & 0xffff:04x}")
    return lines


def quant_vectors(n_rand: int = 3000, seed: int = 2):
    rng = np.random.default_rng(seed)
    vs = [0, 1, -1, 2 ** 31 - 1, -(2 ** 31), 127, -128, 128, 4096, -4096, 10234, -10234]
    vs += [int(v) for v in rng.integers(-(2 ** 31), 2 ** 31 - 1, n_rand)]
    ms = [1, 2, 3, 127, 4096, 10234, 10235, 2 ** 31 - 1, 999983]
    lines = []
    for i, v in enumerate(vs):
        m = int(ms[i % len(ms)])
        for legacy in (0, 1):
            num = int(v) * 127
            if legacy:
                q = int(ref.trunc_div(np.int64(2 * num + m), 2 * m))
            else:
                q = int(ref.rint_div_half_even(np.int64(num), m))
            q = max(-128, min(127, q))
            lines.append(f"{v & 0xFFFFFFFF:08x} {m:08x} {legacy:x} {q & 0xff:02x}")
    return lines


def sat_vectors(n_rand: int = 2000, seed: int = 3):
    rng = np.random.default_rng(seed)
    pairs = [(0, 0), (2 ** 31 - 1, 1), (2 ** 31 - 1, 2 ** 31 - 1), (-(2 ** 31), -1),
             (-(2 ** 31), -(2 ** 31)), (-(2 ** 31), 2 ** 31 - 1), (2 ** 31 - 2, 1)]
    a = [int(v) for v in rng.integers(-(2 ** 31), 2 ** 31 - 1, n_rand)]
    b = [int(v) for v in rng.integers(-(2 ** 31), 2 ** 31 - 1, n_rand)]
    pairs += list(zip(a, b))
    lines = []
    for x, y in pairs:
        s = int(x) + int(y)
        sat = 0
        if s > 2 ** 31 - 1:
            s2, sat = 2 ** 31 - 1, 1
        elif s < -(2 ** 31):
            s2, sat = -(2 ** 31), 1
        else:
            s2 = s
        lines.append(f"{x & 0xFFFFFFFF:08x} {y & 0xFFFFFFFF:08x} "
                     f"{s2 & 0xFFFFFFFF:08x} {sat:x}")
    return lines


def main() -> int:
    os.makedirs(OUT_DIR, exist_ok=True)
    for name, lines in (("weight", weight_vectors()),
                        ("quant", quant_vectors()),
                        ("sat", sat_vectors())):
        path = os.path.join(OUT_DIR, f"{name}.hex")
        with open(path, "w", encoding="ascii") as f:
            f.write("\n".join(lines) + "\n")
        print(f"[vec] {name:6s} {len(lines):6d} 条 → {os.path.relpath(path)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
