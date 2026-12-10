# 如何生成 Golden（自己采集数据 → 出金标 → 与硬件逐字节比对）

> **基准文档**：`docs/测试流程_软件侧_20261028.md`（软件侧执行流程）
> **本文定位**：那份文档讲「拿到现成 golden 怎么跑」；本文讲「**你们自己采集的数据怎么造出同口径的 golden**」
> **交付对象**：在 Linux 下驱动 EFHI-03 IP 的软件/算法工程师

---

## 0. 一句话

**把你们采集的事件（16 B/条）和 APS 帧丢进 `model/gen_golden_from_events.py --layout delivery`，就能得到与交付包完全同格式、同口径的三份金标（`golden_voxel.int32` / `golden_event.int8` / `ldr/frame0_ldr.rgb`），然后按 `测试流程` 的 Step 8 逐字节比对。**

---

## 1. 为什么可以信这套代码（先看这条验证）

用交付包 `case_1` 的**原始输入**（`events/frame0_dvs.rec` + `aps/frame0_4k.bgr`）重跑本脚本，**三份产物与交付包逐字节 0 差异**：

| 文件 | 本脚本输出 sha256（前 16 位） | 交付包 sha256（前 16 位） | 逐字节 diff |
|---|---|---|---|
| `golden_voxel.int32` | `0200c52d3dee9744` | `0200c52d3dee9744` ✅ | **0** |
| `golden_event.int8` | `33c5bb64d6895ab4` | `33c5bb64d6895ab4` ✅ | **0** |
| `ldr/frame0_ldr.rgb` | `41a13e2e9acedc40` | `41a13e2e9acedc40` ✅ | **0** |

统计量也对上：

```
kept=48562      ← 测试流程 §7 期望 ACCEPTED = 48,562
absmax=45175851 ← 测试流程 §7 期望 ABSMAX  = 45,175,851
```

**⇒ 脚本的口径与交付包逐字节等价。你们换自己的数据后，只需保证输入格式和 `--resize3x3` 这类开关对，不用怀疑算法。**

复现命令（在 `efhi_opt_ai/` 下，需要交付包里的原始数据）：
```bash
python model/gen_golden_from_events.py \
    --events  <交付包>/events/frame0_dvs.rec \
    --out     _verify_case1 \
    --aps-bgr <交付包>/aps/frame0_4k.bgr \
    --resize3x3 \
    --t0 2786335 --T-us 10000 --layout delivery
```

---

## 2. 交付物清单

| 文件 | 作用 |
|---|---|
| **`model/gen_golden_from_events.py`** | **主入口**：吃外部事件 bin → 出三份金标（`--layout delivery` 用交付包命名）|
| `model/preprocess_ref.py` | 参考模型核心（体素化 / absmax / 量化 / LDR）。**不要改** |
| `model/event2d_io.py` | 事件记录打包解包（16 B/条）、窗口切分。**不要改** |
| `model/gen_golden.py` | 原版：用合成事件生成（含 `--check-demo`），作为口径基准 |
| `model/window_slicer.py` | 多窗切分（trigger / grid）|

**依赖**：Python 3.10+、`numpy`；只有用 `--ldr-bmp` 读 BMP 时才需要 `opencv-python`。
**已验证环境**：Python 3.13.14 + numpy 2.5.1 + cv2 5.0.0。

---

## 3. 输入格式（与 `测试流程` §3.1 一致）

### 3.1 事件文件（16 B/条，小端）

```
偏移 0-1   x  : u16     像素列 0..1279
偏移 2-3   y  : u16     像素行 0..719
偏移 4     p  : u8      1 = 正极性，0 = 负极性（**不是 0/255**）
偏移 5     pad
偏移 6-7   保留
偏移 8-15  t  : u64     **微秒**
```

**格式自检（跑之前先做这一步）：**

```python
import numpy as np
dt = np.dtype([("x","<u2"),("y","<u2"),("p","u1"),("pad","V3"),("t","<u8")])
assert dt.itemsize == 16
rec = np.fromfile(r"/path/events.rec", dtype=dt)
print("条数", rec.size, "字节数", rec.size*16)
print("x", rec["x"].min(), rec["x"].max())
print("y", rec["y"].min(), rec["y"].max())
print("p 取值集合", np.unique(rec["p"]))      # 必须是 [0 1]
print("t", rec["t"].min(), rec["t"].max())    # 微秒
```

**三个必须成立的检查：**
1. `rec.size * 16 == 文件字节数`
2. `p` 的取值集合 ⊆ `{0, 1}`（若是 `{0,255}`，先 `rec["p"] //= 255`）
3. `t` 是微秒

### 3.2 APS 帧

两种输入任选：

| 参数 | 格式 | 说明 |
|---|---|---|
| `--aps-bgr <file>` | 3840×2160 **BGR**，stride **11520 B/行**，共 **24,883,200 B** | 与 `测试流程` §3.1 的 `aps/frame0_4k.bgr` 完全一致 |
| `--ldr-bmp <file>` | 1280×720 BMP（OpenCV BGR 读入）| 小规模调试用 |

**注意**：`--aps-bgr` 走「4K 原图 + RESIZE3X3」路径（对应硬件 `FLAGS[2]=1`）；给 1280×720 的图时请用 `--ldr-bmp`，否则 ROI 裁剪会错位。

---

## 4. 输出格式（与 `测试流程` §3.2 一致）

`--layout delivery` 时：

| 文件 | 大小 | 格式 |
|---|---|---|
| `golden_voxel.int32` | 9,600,000 B | int32，HWC：`voxel[y][x][bin]`，`y<600, x<800, bin<5` |
| `golden_event.int8` | 2,400,000 B | int8，同形状 |
| `ldr/frame0_ldr.rgb` | 1,440,000 B | RGB888，`ldr[y][x][c]` |
| `events_event2d.bin` | — | 输入事件拷贝（复现用）|
| `manifest.json` | — | 规则 / 统计 / 每文件 SHA256 |
| `SHA256SUMS` | — | `sha256sum -c` 可直接校验 |

`--layout golden`（默认）时用内部回归命名：`voxel_q12_hwc.bin` / `event_int8_hwc.bin` / `ldr_uint8_hwc.bin`。

**读取示例：**

```python
import numpy as np
vox = np.fromfile("golden_voxel.int32", np.int32).reshape(600, 800, 5)
ev8 = np.fromfile("golden_event.int8",  np.int8 ).reshape(600, 800, 5)
ldr = np.fromfile("ldr/frame0_ldr.rgb", np.uint8).reshape(600, 800, 3)
```

**C 在**最内层**（`[y][x][c]`），与硬件 DDR 镜像一致。按 CHW 读会全错位。**

---

## 5. 生成命令

### 5.1 普通口径（`FLAGS[6]=0`，对应 `case_1` / `case_2`）

```bash
cd /path/to/efhi_opt_ai

python model/gen_golden_from_events.py \
    --events   /path/my_events.rec \
    --out      /path/out_case_my \
    --aps-bgr  /path/my_aps_4k.bgr \
    --resize3x3 \
    --t0       <t_end - T_us> \
    --T-us     10000 \
    --layout   delivery
```

**⚠ `--resize3x3` 是必须的**（当你们配 `FLAGS[2]=1`，即 `FLAGS` 的 bit2 置位时）。
交付包 `case_1` / `case_2` 的 `FLAGS = 0x26` 就含这一位，所以这两组必须带 `--resize3x3`；
`FLAGS[2]=0`（不做 4K→720P 缩）时才不带。

**`--t0` 怎么定**：硬件关系是 `t0 = t_end - T_us`，其中 `t_end` 是你们写给 `WINDOW_END(0x010)` 的值，`T_us` 是 `WINDOW_US(0x018)`（软件必须只写 5000 / 10000；RTL 只校验 1..100000，其它值会被静默按 10 ms 算权重）。

**不给 `--t0`** 时默认取事件最小时间戳（等价于 `t_end = t_min + T_us`）。

**`REC_COUNT` 的关系**：`--events` 给的是**整个文件**；本脚本按 `[t0, t0+T)` 过滤，等价于硬件「顺序读 `REC_COUNT` 条 + 按时间戳过滤」。若你们只想用前 N 条，先切片：

```python
rec = np.fromfile("my_events.rec", dtype=dt)[:N]      # N 必须是偶数
rec.tofile("my_events_firstN.rec")
```

### 5.2 `center` 口径（`FLAGS[6]=1`，对应 `case_3`）

**⚠ 注意：参考模型只实现「`t0` 直接给定」这一种窗，不实现 center 计算，也不实现热点剔除。**

center 的换算关系（`测试流程` §6 已验证）：

```
center = exp_end - frame_span // 2
t0     = center - T_us // 2
```

例：`exp_end=2,853,339`、`frame_span=33,931` ⇒ `center=2,836,373` ⇒ `t0=2,831,373`（与 `测试流程` L261 的窗口 `[2,831,373, 2,841,373)` 一致）。

**所以 center 模式可以这样用**：你们自己在 PS 侧算出 `t0`，再用 `--t0` 传给本脚本 —— 结果与硬件 center 路径**等价**（只要你们的 `center` 公式和上面一致）。

**但 `HOT_EN`（热点剔除）参考模型不支持**：若 `HOT_EN=1`，硬件会丢掉落在指定像素上的事件，参考模型不会 ⇒ 这种 case 的金标算不出来。
**建议**：自己数据造 golden 时 `HOT_EN=0`（`FLAGS` 不含 bit 相关位）；要验热点功能，用交付包里的 `case_3` 现成金标。

### 5.3 自检（确认代码没被动过）

```bash
python model/gen_golden_from_events.py --self-check
```

期望：
```
[self] voxel_q12_hwc.bin        OK  n=2400000
[self] event_int8_hwc.bin       OK  n=2400000
[self] stats.events_kept  ref=104303 new=104303 OK
[self] stats.absmax       ref=10236 new=10236 OK
[self] SELF_CHECK_PASS
```

---

## 6. 算法规则（与硬件逐位一致，改任一条就脱钩）

| 项 | 规则 |
|---|---|
| **几何** | 传感器 1280×720；ROI `(x0,y0,w,h)=(240,60,800,600)`；输出 800×600，**不缩放** |
| **ROI 判定** | 半开：`240 <= x < 1040`、`60 <= y < 660` |
| **时间窗** | 半开 `[t0, t0+T)`；`t == t0` 计入，`t == t0+T` **不计入** |
| **权重** | `u_q12 = round_half_even((t-t0)*4*4096/T)`；`c_L = u>>12`；`c_R = c_L+1`；`w_R = u & 0xFFF`；`w_L = 4096-w_R` |
| **累加** | 按事件在文件里的**顺序**逐条累加，int32，**越界饱和**（不是回绕）|
| **absmax** | `M = max|V|`，**整个体素共用一个**（不是逐通道）|
| **量化** | `q = round_half_even(127*V/M)`，`clip[-128,127]`；`M=0` 输出全零 |
| **LDR** | 中心 ROI 裁剪 + **BGR→RGB**，uint8，**无 gamma** |
| **LDR 的 resize（`FLAGS[2]=1`）** | 4K→720P **3×3 面积平均**，定点公式 **`out = (Σ9 + 4) * 1821 >> 14`**（照抄 `ldr_path.sv:31`）。**不是 `sum//9`，不是 `round(sum/9)`** —— 换成任何"更自然"的写法都会在边界差 1 |

**`round_half_even` 是银行家舍入**（0.5 进偶数），不是四舍五入。`np.round` 在部分版本上语义不同，`int(x+0.5)` 是错的 —— 参考模型用的是显式实现的 `rint_div_half_even`。

---

## 7. 与硬件比对的判据（对齐 `测试流程` §1）

| # | 判据 |
|---|---|
| 1 | `STATUS[3] PAIR_READY=1` 且 `STATUS[0] BUSY=0` |
| 2 | `ERROR_CODE = 0` |
| 3 | `ACCEPTED` == `manifest.stats.events_kept` |
| 4 | `ABSMAX` == `manifest.stats.absmax` |
| 5 | `golden_voxel.int32` 与硬件 `voxel.int32` **逐字节**相同 |
| 6 | `golden_event.int8` 与硬件 `event.int8` **逐字节**相同 |
| 7 | `ldr/frame0_ldr.rgb` 与硬件 `ldr.rgb` **逐字节**相同 |

**逐字节比较脚本**（与 `测试流程` Step 8 相同）：

```python
import numpy as np
def cmp(gold, got, name):
    a = np.fromfile(gold, np.uint8); b = np.fromfile(got, np.uint8)
    if a.shape != b.shape:
        print(f'{name}: SIZE MISMATCH {a.shape} vs {b.shape}'); return False
    d = (a != b)
    print(f'{name}: {"PASS" if not d.any() else "FAIL @ %d (%d bytes differ)" % (d.argmax(), d.sum())}')
    return not d.any()

ok  = cmp('golden_voxel.int32', 'voxel.int32', 'voxel')
ok &= cmp('golden_event.int8',  'event.int8',  'event_int8')
ok &= cmp('ldr/frame0_ldr.rgb', 'ldr.rgb',     'ldr')
print('RESULT:', 'PASS' if ok else 'FAIL')
```

**差异定位（前 5 个差异点的坐标）：**

```python
x = np.fromfile('golden_event.int8', np.int8); y = np.fromfile('event.int8', np.int8)
idx = np.nonzero(x != y)[0][:5]
for off in idx:
    c = off % 5; xx = (off // 5) % 800; yy = off // 4000
    print(f"off={off} (y={yy},x={xx},c={c}) golden={x[off]} hw={y[off]}")
```

---

## 8. 常见坑（按踩到概率排序）

| # | 坑 | 现象 | 处理 |
|---|---|---|---|
| 1 | **极性写成 0/255** | 几乎所有像素符号相反 | `rec["p"] //= 255` |
| 2 | **时间戳单位是 ns 或 tick** | `events_kept` 极小或为 0 | 先确认单位，必要时 `/1000` |
| 3 | **按 CHW 读 HWC 文件** | 形状对但内容像噪声 | reshape `(600,800,5)`，C 在最内 |
| 4 | **量化用了四舍五入** | 少量像素差 ±1（负值边界多） | 必须 `round_half_even` |
| 5 | **absmax 按通道算** | 整体偏亮或偏暗，大量像素差 | `M = max(|V|)` 全局 |
| 6 | **窗口用了闭区间** | 边界事件多算几条，`ACCEPTED` 差几个 | `[t0, t0+T)`，`t==t0+T` 不计入 |
| 7 | **累加顺序被打乱** | 饱和时结果不同 | 严格按文件顺序串行累加 |
| 8 | **LDR 加了 gamma 或 resize** | LDR 整体偏差 | 只裁剪 + BGR→RGB |
| 9 | **4K BGR 的 stride 没处理** | LDR 图像斜切/错位 | `--aps-bgr` 已按 `stride=11520` 处理；若你们图带填充，用 `--aps-stride` |
| 10 | **忘了 `--resize3x3`** | LDR 整幅偏移/错位（因为 ROI 坐标是按 720P 算的）| `FLAGS[2]=1` 时必须带；见 §5.1 |
| 11 | **resize 用了 `sum//9` 或 `round(sum/9)`** | LDR 少量像素差 1 | 必须用定点公式 `(Σ9+4)*1821>>14`，脚本已内置 |
| 12 | **`HOT_EN=1` 却用参考模型金标** | 硬件丢了一批事件，`ACCEPTED` 对不上 | 参考模型不支持热点剔除，见 §5.2 |

---

## 9. 三组交付 case 的参数（供对照，来自 `测试流程` §6/§7）

| 寄存器 | case_1_frame0_w0 | case_2_frame0_w1 | case_3_center_hot |
|---|---|---|---|
| `0x080 REC_COUNT` | 97,508 | 97,532 | 649,764 |
| `0x018 WINDOW_US` | 10,000 | 10,000 | 10,000 |
| `0x024 FLAGS` | `0x26` | `0x26` | **`0x66`** |
| `0x010 WINDOW_END` | 2,796,335 | 2,806,335 | 不写 |
| `0x0E8 EXP_END` | — | — | 2,853,339 |
| `0x0F0 FRAME_SPAN` | — | — | 33,931 |
| `0x0A4 ROI_XY` | `0x003C00F0` | 同 | 同 |
| `0x0D0/0x0D4 HOT_EN/HOT0` | 0 / — | 0 / — | 1 / `0x005F0041` |
| **期望 ACCEPTED** | **48,562** | **270** | **4,400** |
| **期望 ABSMAX** | **45,175,851** | **988,750** | **5,894** |

**⇒ 只有 `case_1` 能由本脚本完整复现（已验证 SHA256 一致）。**
**`case_2` 是极稀疏窗（270 条里 244 条在同一像素）、`case_3` 带 center + 热点剔除，都是专门构造的，用现成金标即可。**

---

## 10. 已知限制（务必先看）

| 限制 | 影响 | 说明 |
|---|---|---|
| **不支持 `HOT_EN` 热点剔除** | 开了 `HOT_EN=1` 的窗算不出金标 | 见 §5.2，用 `HOT_EN=0` 或现成 `case_3` |
| **不支持 center 自动计算** | 需自己算 `t0` 再用 `--t0` 传入 | 公式见 §5.2，已验证与硬件一致 |
| ~~不支持 resize 3×3~~ | **已支持** | `--resize3x3`，定点公式 `(Σ9+4)*1821>>14`，已用交付包 `case_1` 验证逐字节 0 差异 |
| **不支持多未完成/时序相关行为** | 参考模型只算数值结果，不管时序 | 时序/带宽问题需硬件侧单独测 |

---

## 11. 快速索引

```bash
# 0) 自检（证明代码没被动过）
python model/gen_golden_from_events.py --self-check

# 1) 复现交付包 case_1（验证环境 + 口径）
python model/gen_golden_from_events.py \
    --events out_golden_real/frame_w0/events_event2d.bin \
    --out _verify_case1 --t0 2786335 --T-us 10000 --layout delivery

# 2) 用自己的数据生成（普通口径）
python model/gen_golden_from_events.py \
    --events /path/my.rec --out /path/out_my \
    --aps-bgr /path/my_aps_4k.bgr \
    --t0 <t_end-T_us> --T-us 10000 --layout delivery

# 3) 原版（合成数据，确认口径没漂）
python model/gen_golden.py --out out_golden --check-demo
```

**出问题先做两件事：**
1. 跑 `--self-check`，确认代码没被改
2. 用 §3.1 的自检脚本确认输入格式（尤其 `p` 的取值集合和 `t` 的单位）
