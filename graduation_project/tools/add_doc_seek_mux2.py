import io, os
ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
p = os.path.join(ROOT, "docs", "真实数据吞吐与4K_resize方案.md")
s = io.open(p, encoding="utf-8").read()
mark = "### 2.7 【v2】窗定位(seek) 与 mux 事件读的耦合"
if mark in s:
    print("  已存在 ✓"); raise SystemExit
s += """

### 2.7 【v2】窗定位(seek) 与 mux 事件读的耦合（2026-10-16 发现，未解决）

**接口口径（用户明确 ✓）**：PS 给 `EVT_ADDR` = **全帧 67 ms 事件基址**、`REC_COUNT` = **全帧条数**（≈650k）
⇒ IP 必须自己定位 `[t_end−T, t_end)`，否则读完整帧 = 650k×16.3 拍 ≈ **106 ms**（板上 ≈150 ms ✗✗ 超预算 2.3×）。

**已实现并单元验证 ✓**（`evt_reader` = 两段二分 + 精确突发）：
```
S_SK_REQ / S_SK_RD / S_SK_GO：phase0 找 start（首个 ts ≥ t0）、phase1 找 end（首个 ts ≥ t1）
顺流读长 = ceil((end − start) / 2)（精确、无 +2 余量 ✓ —— 因为**突发不能被中途取消** ✗，必须先算准 ✓）
单元 tb_evt_seek 3 用例（窗在帧尾/帧首/帧中）全 PASS ✓：beat = 66 / 70 / 70（未 seek 时 502 ✗）
数据前提：真实 dvs_events.bin 的 ts 在 offset 8(u32 µs)，**100% 单调**（649763/649763、657153/657153 ✓）
```

**E2E 新问题 ✗**（`frame1_w0`，窗恰为帧首 10 ms）：
```
ACCEPTED = 38310 ✓（与套件清单逐字吻合）· DROPPED = 59758 ✓ · evt = 625657 拍 ✓
整窗 24.96 → 15.10 ms ✓✓（seek 生效、收益兑现 ✓）
[cmp] voxel_q12 diff @0: exp=00 got=b7 ✗ —— 金标前 1792 B 全 0（该区域真无事件），DUT 却写了数据 ✗
⇒ **计数对、内容错位** ✗：被喂给引擎的事件集合/顺序被破坏 ✗
```

**根因假设 ✓（高度可疑）**：探测读是**独立的 1-beat EV 类目读**，与随后主突发在同一类目背靠背
⇒ 踩坏 mux 的"**事件读段间续传上下文**"（源码注释：`ev_en 必须排除 SC 读！SC 读不写 rd_kind_q
（为保留事件读的段间续传上下文）` ✗）⇒ 主突发 beat 归属/顺序错乱 ✗。
**单元 TB 的读桩太理想，抓不到这一层** ✗ —— 这是本轮暴露的 **TDD 缺口** ✓。

**下一步（顺序 ✓）**
1. 先写**能抓到的测试**（TDD ✗→✓）：在 mux 单元级或 E2E 造"1-beat 探测读 + 长突发"序列，断言数据归属正确
2. 修 mux：让探测读**不污染**事件读续传上下文（独立 kind，或探测后强制重同步 ✓）
3. 复跑真实 6 窗（全帧口径 + `+WIN_IDX=n`）⇒ 应三条逐字节 PASS ✓ 且整窗 ≈15 ms ✓

**TB 用法**（已支持 ✓）：`+WIN_IDX=n` ⇒ `t_end = 帧首 ts + (n+1)×T`
"""
io.open(p, "w", encoding="utf-8").write(s)
print("  §2.7 已写入 ✓", os.path.getsize(p), "B")
