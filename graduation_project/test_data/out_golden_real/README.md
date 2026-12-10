# 真实数据 golden（预处理 IP × tb_efhi_preprocess）

来源：`data/frame{1}/{dvs_events.bin, aps_frame_resized.raw}`（真实相机，见各目录 `format_info.txt`）
窗长：T = 10000 µs（RTL 合法值 5000 / 10000）；窗尾附 512 条窗外记录用于验证窗口过滤
ROI：[240, 60, 800, 600]（1280×720 → 800×600 中心裁剪）

本目录共 6 个 golden（每个子目录 = 一次 TB 运行）：

| 文件 | 用途 |
|---|---|
| `events_event2d.bin` | 事件激励（16 B/记录，直接进 DDR 模型 EVT_BASE=0） |
| `voxel_q12_hwc.bin` | 中间级 Q12 int32 体素 [600,800,5]，比 `SCRATCH_A`（9.6 MB） |
| `event_int8_hwc.bin` | 最终 int8 张量 [600,800,5]，比 `EVENT_OUT_BASE`（2.4 MB） |
| `aps_frame_<ds>.bin` | LDR 输入镜像（1280×720 BGR，与 `aps_frame_resized.raw` 逐字节相同） |
| `ldr_golden_<ds>.bin` | LDR 输出 [600,800,3] uint8，比 `LDR_OUT_BASE`（1.44 MB） |
| `manifest.json` | 口径 / 统计 / 寄存器配方 / `rtl_expect` 期望回读 / sha256 |

## 跑法

```
cd msim
do ../out_golden_real/run_all.do          # 或用 manifest.json 里的单窗命令
```

单窗命令（在 `msim/` 下）：

```
vsim -c -onfinish stop work.tb_efhi_preprocess +GOLDEN_DIR=../out_golden_real/<golden_dir> +MAX_CYCLES=60000000 +LDR_FRAME=<ds>
run -all
```

判据：`==> E2E COMPARE: PASS`、`ERROR_CODE = 0`、`PC-ERR = 0`，
且 `ACCEPTED/DROPPED/DROP_ROI/ABSMAX` 与 `manifest.json` 的 `rtl_expect` 一致。

## 口径要点（与 `rtl/rtl/*.sv` 逐位一致）

* 权重：`u_Q12 = round_half_even((t-t0)*4*4096/T)`，`bin_L = u>>12`，`w_R = u&0xFFF`，`w_L = 4096-w_R`
* 累加：按事件序 int32 饱和；体素布局 HWC（`(y*800+x)*5+c`）
* 量化：`M = max|V|`（整体素），`q = round_half_even(127V/M)` clip 到 [-128,127]；`M=0` 走全零快路径
* LDR：仅 ROI 裁剪 + BGR→RGB（无 gamma、无 resize）
* `t0` 由 TB 按 `min(t)` 从 `events_event2d.bin` 自行求得（= 本目录 golden 的窗起点）
* `DROPPED` 期望值含 `+4`：evt_reader 的 `total_beats = ceil(REC_COUNT/2) + 2` 余量 beat（全 0 记录 → 窗外丢弃）

| golden | 窗 | t0 (µs) | 窗内事件 | ACCEPTED | DROP_ROI | M | sat |
|---|---|---|---|---|---|---|---|
| `frame_w0` | w0 | 2786335 | 96996 | 48562 | 48434 | 45175851 | 0 |
| `frame_w1` | w1 | 2796335 | 97019 | 48514 | 48505 | 45212976 | 0 |
| `frame_w6` | w6 | 2846335 | 67907 | 33978 | 33929 | 45073325 | 0 |
| `frame1_w0` | w0 | 2915303 | 98068 | 38310 | 59758 | 26893630 | 0 |
| `frame1_w3` | w3 | 2945303 | 98076 | 38244 | 59832 | 26893880 | 0 |
| `frame1_w6` | w6 | 2975303 | 68671 | 27053 | 41618 | 26651694 | 0 |

每条 golden 的期望寄存器回读值见各自 `manifest.json` 的 `rtl_expect`。


## v2 更新（2026-10-16）

- 6 个窗已切换为 **v2 口径**：APS 输入 = **4K 原图**（data/<frame>/aps_frame.raw ✓，24.88 MB），ldr_golden_*.bin = ps_frame_resized.raw 的 **ROI(240,60,800,600) + BGR→RGB 交换** ✓
- 运行：+define+TB_APS4K（stride 11520 + FLAGS[2] resize3x3 ✓）
- **复现**：python tools/run_real_suite_4k.py（替换输入/金标）→ python tools/run_real_suite_4k_all.py（跑 6 窗 ✓）
- 大体积文件不入库（gitignore ✓），由上述脚本从 D:\1.Project\3DGS\DVS_camera\data 生成 ✓
- 实测：6 窗 ACC 全部与清单一致 ✓、三条输出全部逐字节 PASS ✓、整窗 23.1~26.6 ms ✓（对 15fps 预算 66.7 ms 余量 ≥2.5× ✓✓）


## 责任边界（重要 ✓）

- **APS 与 DVS 的时间配对/对齐由 PS 负责** ✗：PS 给出 `WINDOW_END`(t_end) + `EVT_ADDR` + `REC_COUNT`，
  IP 只按其执行 `t0 ≤ t < t1`（`t0 = t_end − T` 由 IP 自算 ✓）与 ROI 判定 ✓，**不交叉校验两路时间戳** ✓。
- 因此本套件验证的是：**同一窗内、两路数据各自的处理正确性**（事件侧金标只依赖事件+窗配置 ✓；LDR 金标只依赖 APS+ROI ✓）。
- 时间对齐的正确性需在 **PS 侧**单独验证 ⚠。

## v2 实测（6 窗，2026-10-16）

| 窗 | ACCEPTED | 整窗(ms) | voxel_q12 | event_int8 | ldr_u8 |
|---|---|---|---|---|---|
| frame_w0 | 48,562 | 26.60 | PASS | PASS | PASS |
| frame_w1 | 48,514 | 26.59 | PASS | PASS | PASS |
| frame_w6 | 33,978 | 24.22 | PASS | PASS | PASS |
| frame1_w0 | 38,310 | 24.96 | PASS | PASS | PASS |
| frame1_w3 | 38,244 | 24.95 | PASS | PASS | PASS |
| frame1_w6 | 27,053 | 23.12 | PASS | PASS | PASS |

（预算 66.7 ms @15fps ⇒ 最差窗余量 ≥2.5× ✓）
