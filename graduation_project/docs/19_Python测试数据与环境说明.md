# 19. Python 测试数据与环境说明（毕设用）

> 用于 agent 重做毕设时：生成 golden、运行回归、与 RTL 仿真输出逐字节比对。  
> 所有脚本与数据整理自原工程 `model/`、`out_golden/`、`out_golden_small/`。

---

## 一、目录布局（在本毕设包内）

```
graduation_project/
├── model/                      # Python 行为参考模型（6 文件）
│   ├── preprocess_ref.py       # 核心参考模型：事件→Q12体素→absmax→int8量化→LDR
│   ├── event2d_io.py           # Event2D 16B 记录读写/合成/窗口切分
│   ├── gen_golden.py           # golden 产物生成 + 与 demo golden 逐字节自检
│   ├── gen_golden_from_events.py
│   ├── gen_golden_real.py
│   ├── regression.py           # 8 项边界/口径回归（无需仿真器，立即可跑）
│   └── window_slicer.py
├── test_data/                  # 测试数据与 golden（可直接比对）
│   ├── out_golden/             # 合成 golden（20 万事件，T=10ms，seed=0）
│   │   ├── events_event2d.bin  # 事件激励（3.2 MB，16 B/记录）
│   │   ├── voxel_q12_hwc.bin   # Q12 int32 体素 golden [600,800,5]（9.6 MB）
│   │   ├── event_int8_hwc.bin  # int8 最终张量 golden [600,800,5]（2.4 MB）
│   │   ├── manifest.json       # 口径/统计/SHA256（见下文）
│   │   └── SHA256SUMS
│   └── out_golden_small/       # 冒烟 golden（极小，快速验证）
│       ├── events_event2d.bin
│       └── aps_frame_0000.bin
├── rtl/                        # RTL 源码（可综合）
├── sim/                        # ModelSim TB（tb_efhi_preprocess 端到端比对）
└── docs/
    └── 19_Python测试数据与环境说明.md   # 本文
```

---

## 二、运行环境

| 项 | 要求 | 备注 |
|:---|:----:|------|
| Python | 3.8+ | 推荐 3.10 |
| 依赖库 | `numpy` | 唯一第三方依赖（用于数组运算与二进制 I/O） |
| 仿真器（可选） | ModelSim / Vivado XSIM | 仅需运行 RTL 端到端 TB 时使用 |
| 操作系统 | Windows / Linux | 脚本为跨平台 Python |

### 安装依赖
```powershell
# 在 graduation_project/ 目录下
python -m pip install --upgrade pip
python -m pip install numpy
```

验证安装：
```powershell
python -c "import numpy; print(numpy.__version__)"
```

---

## 三、快速验证步骤（推荐顺序）

### 步骤 1：运行参考模型回归（无需仿真器，秒级）
```powershell
cd graduation_project\model
python regression.py
```
预期输出：
```
[regression] 边界与口径回归

  [PASS] 空窗 → M=0 全零                    ...
  [PASS] 单事件窗 → 权重分配                ...
  ...
  ==> 9/9 PASS
```
这 8 项覆盖：空窗、单事件、u 恰为整数、末节点不掉出、int32 饱和、累加正确性、舍入开关、权重模式。  
**全部 PASS 才说明参考模型口径正确，可作为后续 golden 的可信基准。**

### 步骤 2：生成合成 golden（可复现）
```powershell
cd graduation_project\model
python gen_golden.py --out ..\test_data\out_golden --n 200000 --seed 0 --T-us 10000
```
产物（与 `test_data/out_golden/` 一致）：
- `events_event2d.bin`：3.2 MB，20 万条 16 B 记录
- `voxel_q12_hwc.bin`：9.6 MB，int32 [600,800,5]
- `event_int8_hwc.bin`：2.4 MB，int8 [600,800,5]
- `manifest.json`：口径规则、统计、SHA256
- `SHA256SUMS`

manifest 关键字段示例：
```json
{
  "stats": {"events_total": 200000, "events_kept": 104303, "absmax": 10236, "saturated": false, "T_us": 10000},
  "files": {
    "voxel_q12_hwc.bin": {"dtype": "int32", "shape": [600, 800, 5], "bytes": 9600000},
    "event_int8_hwc.bin": {"dtype": "int8",  "shape": [600, 800, 5], "bytes": 2400000}
  }
}
```

### 步骤 3：与 demo golden 逐字节自检（可选，需 demo 目录）
```powershell
python gen_golden.py --check-demo
```
预期：`[check-demo] 结论: 逐字节一致 PASS`  
（此步需原工程 `rehdr06_cpu_run/golden_demo/` 下的 golden 产物，本包未随附，缺失时自动 SKIP。）

---

## 四、与 RTL 仿真输出比对（端到端）

RTL 端到端 TB `sim/tb_efhi_preprocess.sv` 运行结束后会将三路输出写入二进制文件（通过 `+OUT_DIR=` 或层次导出），与 `test_data/out_golden/` 做逐字节比对：

```python
# 示例比对脚本（学生可自行编写，放在 model/ 或 tools/）
import numpy as np
ref_vox = np.fromfile('test_data/out_golden/voxel_q12_hwc.bin', dtype=np.int32).reshape(600,800,5)
rtl_vox = np.fromfile('rtl_sim_out/voxel_q12.bin',   dtype=np.int32).reshape(600,800,5)
print('voxel  diff:', int((ref_vox != rtl_vox).sum()))

ref_evt = np.fromfile('test_data/out_golden/event_int8_hwc.bin', dtype=np.int8).reshape(600,800,5)
rtl_evt = np.fromfile('rtl_sim_out/event_int8.bin', dtype=np.int8).reshape(600,800,5)
print('event8 diff:', int((ref_evt != rtl_evt).sum()))
```

**签核标准**：三路输出与 golden 逐字节差异为 0，且 RTL `ERROR_CODE = 0`、`ACCEPTED` 与 manifest 中的 `events_kept` 一致。

---

## 五、关键口径（与 RTL 逐位一致，修改前必读）

这些规则在 `model/preprocess_ref.py` 与 RTL 中保持一致，学生重做时不可随意改动：

| 规则 | 说明 |
|------|------|
| 记录布局 | 16 B / 条：`x(u16) @0, y(u16) @2, p(u8) @4, pad(3B) @5, t(u64) @8`，小端 |
| 时间窗 | 半开区间 `[t0, t0 + T)`，`T` 合法值 5000 / 10000 µs；`t0 = t_end − T`（由 IP 自算） |
| ROI | `[x0=240, y0=60, w=800, h=600]`（1280×720 → 800×600 中心裁剪） |
| Q12 权重 | `u_Q12 = round_half_even((t−t0)·4·4096 / T)`；`bin_L = u >> 12`；`w_R = u & 0xFFF`；`w_L = 4096 − w_R`；`w_L + w_R ≡ 4096` |
| 极性 | `p=0 → −1`, `p=1 → +1` |
| 累加 | 按事件序 int32 饱和加法；越界置 sat 标志（`ERROR_CODE=2`） |
| 量化 | `M = max\|V\|`（全体素）；`q = round_half_even(127·V / M)`，clip 到 `[-128, 127]`；`M=0` 全零快路径 |
| 舍入模式 | `tie_even`（硬件默认，`FLAGS.bit3=0`）/ `legacy`（`trunc(127·V/M + 0.5)`，`FLAGS.bit3=1`） |
| 体素布局 | HWC 行优先：索引 `(y·800 + x)·5 + c` |
| LDR | 仅中心 ROI 裁剪 + `BGR → RGB`，无 gamma、无 resize，uint8 |

---

## 六、真实数据 golden（4K，大体积，不随本包入库）

原工程 `out_golden_real/` 含 6 窗真实相机数据 golden（事件 + 4K APS → LDR），单窗输出达 MB 级，**未随本包入库**（原工程 `.gitignore` 已屏蔽）。如学生需要真实数据验证：

- 源数据：`d:\1.Project\3DGS\DVS_camera\data\frame{1}\{dvs_events.bin, aps_frame.raw}`
- 生成脚本：`d:\1.Project\3DGS\DVS_camera\efhi_opt_ai\tools\run_real_suite_4k_all.py`
- TB 命令（在 `msim/` 下）：`vsim -c work.tb_efhi_preprocess +GOLDEN_DIR=../out_golden_real/<dir> +MAX_CYCLES=60000000 +LDR_FRAME=<ds>`

实测结论（供参考，非签核）：6 窗三路输出逐字节 PASS，整窗耗时 23.1~26.6 ms（15 fps 预算 66.7 ms，余量 ≥2.5×）。

---

## 七、给 agent/学生的建议操作流

1. **先跑 `python model/regression.py`**，确认 9/9 PASS，建立对参考模型口径的信任。
2. **运行 `python model/gen_golden.py --out ...`** 生成自己的 golden，校验 SHA256 与 `test_data/out_golden/manifest.json` 一致。
3. **跑 RTL 仿真** `sim/tb_efhi_preprocess.sv`（或 `tb_axi_mux_selfcheck.sv` 仅验 MUX）。
4. **用 Python 把 RTL 输出二进制文件与 golden 逐字节比对**，差异须为 0。
5. 若改动 RTL，重复步骤 3~4，并确认 `ERROR_CODE = 0`、`ERROR_CODE` 无新增非零值。

---

> 来源：`d:\1.Project\3DGS\DVS_camera\efhi_opt_ai\{model, out_golden, out_golden_small}`，基线 commit `79ca378d`（`opt/wip-ai`）。
