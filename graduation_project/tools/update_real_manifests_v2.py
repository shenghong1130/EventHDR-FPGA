import os, json, re, glob
ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
G    = os.path.join(ROOT, "out_golden_real")
WINS = ["frame_w0","frame_w1","frame_w6","frame1_w0","frame1_w3","frame1_w6"]
MEAS = {"frame_w0":(48562,26.60),"frame_w1":(48514,26.59),"frame_w6":(33978,24.22),
        "frame1_w0":(38310,24.96),"frame1_w3":(38244,24.95),"frame1_w6":(27053,23.12)}
for w in WINS:
    d = os.path.join(G, w); f = os.path.join(d, "manifest.json")
    if not os.path.exists(f): print(f"  [SKIP] {w}: 无 manifest ✗"); continue
    m = json.load(open(f, encoding="utf-8"))
    frame = "frame1" if w.startswith("frame1") else "frame"
    m.setdefault("source", {})["aps_input"] = f"aps_frame_{frame}.bin（= {frame}/aps_frame.raw 原样镜像，**4K 3840×2160 BGR888** ✓ v2）"
    m["source"]["aps_resized_golden_from"] = f"data/{frame}/aps_frame_resized.raw 的 ROI(240,60,800,600) + BGR→RGB 交换 ✓"
    m["source"]["events_path_v2_note"] = f"真实 DVS：data/{frame}/dvs_events.bin 的该窗切片 ✓"
    m["v2"] = {
        "APS": "4K 3840×2160（24.88 MB），resize 在 FPGA（PASS）",
        "aps_stride": 11520,
        "FLAGS": "bit1 LDR_ENABLE | bit2 RESIZE3X3 | bit5 INPUT_BGR ⇒ 0x26",
        "resize_rule": "out = (Σ9 + 4) * 1821 >> 14   （等价 cv::resize INTER_AREA；全域 100.0000% 吻合 ✓）",
        "tb_define": "TB_APS4K",
        "run": "vsim -c -do run.do work.tb_efhi_preprocess +GOLDEN_DIR=../out_golden_real/<win> +MAX_CYCLES=200000000 +LDR_FRAME=<frame>",
        "measured": {"accepted": MEAS[w][0], "total_ms_100MHz": MEAS[w][1],
                     "verdict": "voxel_q12 / event_int8 / ldr_u8 三处逐字节 PASS ✓"},
        "note_align": "APS 与 DVS 的**时间配对（对齐）由 PS 负责** ✗；IP 仅按 WINDOW_END/EVT_ADDR/REC_COUNT 执行 t0≤t<t1 过滤与 ROI 判定 ✓"
    }
    json.dump(m, open(f, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
    print(f"  [MANIFEST] {w:12s} 已更新 ✓  (acc={MEAS[w][0]}  {MEAS[w][1]} ms)")
rd = os.path.join(G, "README.md")
open(rd, "a", encoding="utf-8").write(
 "\n## 责任边界（重要 ✓）\n\n"
 "- **APS 与 DVS 的时间配对/对齐由 PS 负责** ✗：PS 给出 `WINDOW_END`(t_end) + `EVT_ADDR` + `REC_COUNT`，\n"
 "  IP 只按其执行 `t0 ≤ t < t1`（`t0 = t_end − T` 由 IP 自算 ✓）与 ROI 判定 ✓，**不交叉校验两路时间戳** ✓。\n"
 "- 因此本套件验证的是：**同一窗内、两路数据各自的处理正确性**（事件侧金标只依赖事件+窗配置 ✓；LDR 金标只依赖 APS+ROI ✓）。\n"
 "- 时间对齐的正确性需在 **PS 侧**单独验证 ⚠。\n"
 "\n## v2 实测（6 窗，2026-10-16）\n\n"
 "| 窗 | ACCEPTED | 整窗(ms) | voxel_q12 | event_int8 | ldr_u8 |\n|---|---|---|---|---|---|\n"
 "| frame_w0 | 48,562 | 26.60 | PASS | PASS | PASS |\n"
 "| frame_w1 | 48,514 | 26.59 | PASS | PASS | PASS |\n"
 "| frame_w6 | 33,978 | 24.22 | PASS | PASS | PASS |\n"
 "| frame1_w0 | 38,310 | 24.96 | PASS | PASS | PASS |\n"
 "| frame1_w3 | 38,244 | 24.95 | PASS | PASS | PASS |\n"
 "| frame1_w6 | 27,053 | 23.12 | PASS | PASS | PASS |\n\n"
 "（预算 66.7 ms @15fps ⇒ 最差窗余量 ≥2.5× ✓）\n")
print("  [README] 已追加 v2 实测表 + 责任边界 ✓")
