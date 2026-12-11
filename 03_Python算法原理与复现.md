# EventHDR-FPGA 学习笔记 03：Python算法原理与复现

> 定位：软件算法复现。先读 [01理论](01_EventHDR-FPGA_项目背景与理论基础.md) 与 [02代码地图和数据索引](02_项目目录结构与代码框架.md)。本文以原 model 函数与真实执行为主；独立教学实现只作辅助。
>
> 实验日期：2026-12-11，Windows PowerShell。原始Python/RTL/TB/Tcl、输入及既有Golden保持原状；已有web改动未触碰。本次未进行RTL仿真、综合实现、上板或NPU推理。

本章目标：理解CPU与RTL的分工，独立加载数据，读懂并执行原函数，检查各阶段shape/dtype/布局和数值规则，逐元素验证Golden，为04建立有配置和hash的软件基线。

## 七阶段学习路线

| 阶段 | 文档 | 核心任务 |
|---|---|---|
| 01 理论学习 | [01_EventHDR-FPGA_项目背景与理论基础.md](01_EventHDR-FPGA_项目背景与理论基础.md) | 理解成像、算法、硬件与系统概念 |
| 02 工程学习 | [02_项目目录结构与代码框架.md](02_项目目录结构与代码框架.md) | 定位目录、数据、源码职责与工程连接 |
| **03 软件算法复现（当前章节）** | **[03_Python算法原理与复现.md](03_Python算法原理与复现.md)** | **执行原 Python、检查中间结果与 Golden** |
| 04 硬件算法复现 | 04_RTL模块原理与功能仿真.md | 理解 RTL 并运行模块与顶层功能仿真 |
| 05 FPGA工程复现 | 05_IP核封装与Vivado工程构建.md | 封装 IP、修复构建依赖并生成 Vivado 工程 |
| 06 系统复现 | 06_PS与PL软硬件协同及板级复现.md | 完成 PS/PL 接口、缓存管理与板级验证 |
| 07 研究与创新 | 07_性能分析与优化.md | 在正确性基线上测量并优化性能 |

## 目录

- [0. 本次完成情况](#0-本次完成情况)
- [1. Python与RTL的关系](#1-python与rtl的关系)
- [2. 环境与入口](#2-环境与入口)
- [3. 实际输入](#3-实际输入)
- [4. 整体数据流](#4-整体数据流)
- [5. Event2D、切窗与ROI](#5-event2d切窗与roi)
- [6. Q12与Voxel累加](#6-q12与voxel累加)
- [7. Absmax与INT8](#7-absmax与int8)
- [8. APS预处理](#8-aps预处理)
- [9. 布局与输出](#9-布局与输出)
- [10. 正式运行原项目](#10-正式运行原项目)
- [11. 中间结果可视化](#11-中间结果可视化)
- [12. 独立教学实验](#12-独立教学实验)
- [13. Golden比较与配置诊断](#13-golden比较与配置诊断)
- [14. Python与RTL功能地图](#14-python与rtl功能地图)
- [15. 交付索引](#15-交付索引)
- [本章总结](#本章总结)
- [本章学习验收](#本章学习验收)
- [下一阶段](#下一阶段)
- [参考资料](#参考资料)

## 0. 本次完成情况

原回归 **9/9 PASS**、原切窗自检ALL PASS、两个原生成器一致性自检PASS。合成输入重复生成两次，所有文件SHA256相同；Q12/INT8与既有基线逐元素相同。五幅720p APS裁剪、两组4K APS缩放/裁剪的LDR全部一致。

六窗按现存全帧文件重算，五窗Q12/INT8一致，frame_w1与旧清单不一致。查软件交付说明后确认：其实际Golden是case2的前97532条输入；按此配置运行则一致。gold_4k_c3对应case3中心窗和热点剔除；补充配置适配后调用原核心模型，三路输出均一致。首轮配置不匹配的FAIL和首差异仍保留在§13。

六窗配套APS/LDR缺失，外部demo及采集format_info缺失，因此不声称六窗双路端到端通过。还确认了center说明文字式的1µs舍入差异，以及Python最后clip与RTL逐次饱和的语义差异。软件PASS不是硬件签核。

## 1. Python与RTL的关系

Python由解释器驱动CPU执行，NumPy数组运算通常进入已编译的数值实现。RTL描述组合逻辑和随时钟更新的寄存器行为；Vivado综合、实现后形成LUT、FF、DSP、RAM及连线，下载配置后在PL执行。共同数学算法不要求共同程序结构。

| Python操作 | RTL可能采用的电路 |
|---|---|
| 加减法 | 加减器、进位链 |
| 乘法 | DSP或LUT |
| 除法 | 除法器、倒数乘法、移位与余数校正 |
| 条件判断 | 比较器、多路选择器、使能 |
| 循环 | 状态机、流水线或展开并行 |
| 变量 | 信号、寄存器或存储位置 |
| 数组 | BRAM、URAM、DDR与地址发生器 |
| 数组累加 | 地址计算、读改写、冲突与顺序管理 |
| 函数 | 组合逻辑、时序逻辑或模块协作 |

不是固定一对一转换。本项目没有Python自动转RTL工具链，参考模型与RTL分别人工实现。Python对确定输入产生参考值，所以可生成Golden；硬件还必须处理寄存器、握手、流水线、DDR延迟、CDC、abort/drain与irq。

Q12的共同约定：

$$u_Q=\operatorname{round}_{even}\left(\frac{(t-t_0)16384}{T}\right)$$

~~~text
共同数学约定
|-- 原Python: rint_div_half_even(dt * 16384, T)
|   --> CPU执行，产生参考数组
|-- 当前RTL: (dt * K_Q + 2^27) >> 28
    --> Vivado综合/实现，形成PL电路
~~~

当前q12_weight有效代码只保留B=28倒数乘法；头注释的use_exact/组合除法已过时。T5000的K879609302，T10000的K439804651；本次穷举dt∈[0,T]共15002点，源码表达式比较差异0，未执行RTL。

## 2. 环境与入口

| 项目 | 本次实际值 |
|---|---|
| Python | 3.13.12  /  packaged by Anaconda, Inc.  /  (main, Feb 24 2026, 16:05:56) [MSC v.1942 64 bit (AMD64)] |
| 解释器 | C:\Users\scsm11\miniconda3\python.exe |
| 系统 | Windows-11-10.0.26200-SP0 |
| numpy | 2.5.2 |
| matplotlib | 3.11.2 |
| Pillow | 12.3.0 |
| opencv-python | 5.0.0.93 |

原数值模型依赖NumPy；BMP路径按需导入cv2，本次raw APS路径不需要cv2。Matplotlib绘图，Pillow用于PNG检查。本次使用已有环境，未修改全局依赖。源码有 int | None 注解，建议Python3.10+；旧说明“3.8+”不能当作已测试兼容承诺。

PowerShell从仓库根目录执行：

~~~powershell
Set-Location 'D:\我\大学\program\EventHDR-FPGA'
$env:PYTHONDONTWRITEBYTECODE = '1'
$env:PYTHONIOENCODING = 'utf-8'
python --version
python -c "import numpy, matplotlib; print(numpy.__version__, matplotlib.__version__)"
python -B experiments/03_python/scripts/reproduce.py
python -B experiments/03_python/scripts/check_additional.py
python -B experiments/03_python/scripts/plot_results.py
~~~

第一条实验脚本通过subprocess执行原CLI并保存日志，第二条做案例适配/原量化检查/旧教学交叉比较，第三条生成图。换电脑缺依赖时可用项目外虚拟环境安装numpy matplotlib。无需Vivado；-B避免在原目录生成__pycache__。

| 原文件 | 实际入口参数 | 用途 |
|---|---|---|
| regression.py | 无参数 | 9项边界/口径回归 |
| window_slicer.py | --selftest | 切窗、同µs簇、余量及排序 |
| gen_golden.py | --out --n --seed --T-us --mode --weight-mode | 合成输入和Golden；可选--ldr-bmp |
| 同上 | --check-demo | 依赖外部demo，缺失SKIP且rc1 |
| gen_golden_from_events.py | --events --out --t0 --T-us | 已有Event2D；默认t0=min(t) |
| 同上 | --aps-bgr --aps-stride --resize3x3 | raw默认4K/stride11520，resize显式启用 |
| 同上 | --layout golden / delivery | 输出命名 |
| 同上 | --self-check | 合成20万事件检查两个生成器一致 |
| gen_golden_real.py | 无 | 0B空文件，不能当复现入口 |

七文件职责及导入关系见02§3。便捷函数preprocess_one_window会unpack→voxel→quant；原生成器直接调用voxel/quant，不经过该便捷函数。源码实例/调用图不能仅由函数名推测。

## 3. 实际输入

第一次使用 graduation_project/test_data/out_golden/events_event2d.bin：200000条、3200000B，synth(seed=0)可再生成；APS选同目录aps_frame_0000.bin：720p BGR、2764800B。完整resize使用gold_4k/aps_frame_0000.bin：2160×3840×3 BGR、24883200B。

“real”不是采集证明。README/manifest声称frame/frame1来自真实相机；frame现有完整文件SHA256为b7397712e5e6ee099bd05100d5286b6977db075e3a21268ed0c20f54c164031c，与source字段和交付说明一致，证明文件身份联系，不能证明采集过程、型号、标定和时间配对。format_info、原APS/raw、index.csv、采集配置缺失，检查的外部旧D盘路径不存在。

历史C++引用外部dataset/val下LDR/event/HDR/9c和NPU环境，未随包完整提供。没有可确认的公共数据集名称和下载URL，不猜造链接。make_aps_frame.py需要外部BMP与Golden，构造的是720p测试画布，不等于采集。4K目录也缺完整生成配置；照片内容不能替代来源证据。

现有文件足以运行原模型，不因无相机而跳过。详细路径、格式、字节数和读取工具见 [02数据索引](02_项目目录结构与代码框架.md#数据索引)。

以下代码可保存到实验目录，或在仓库根目录python -B交互会话执行：

~~~python
from pathlib import Path
import sys
import numpy as np
sys.path.insert(0, str(Path('graduation_project/model').resolve()))
import event2d_io as eio
import preprocess_ref as ref
import gen_golden_from_events as gg

p = Path('graduation_project/test_data/out_golden/events_event2d.bin')
assert p.stat().st_size == 3_200_000
rec = eio.read_records(str(p))
x,y,pol,t = eio.unpack_records(rec)
assert rec.shape == (200000,) and rec.dtype.itemsize == 16
assert eio.check_ordered(t) and set(np.unique(pol)) <= {0,1}
assert np.all(x < 1280) and np.all(y < 720)
vox, event, M, sat = ref.preprocess_one_window(rec, 0, 10000)
print(vox.shape, vox.dtype, M, sat)  # (5,600,800) int32 10236 False

p = Path('graduation_project/test_data/out_golden/aps_frame_0000.bin')
assert p.stat().st_size == 2764800
aps = np.fromfile(p, np.uint8).reshape(720,1280,3)
ldr = ref.ldr_prepare(aps, bgr_in=True)
assert ldr.shape == (600,800,3) and ldr.nbytes == 1440000

p = Path('graduation_project/test_data/gold_4k/aps_frame_0000.bin')
assert p.stat().st_size == 2160*11520
aps4k = np.fromfile(p, np.uint8).reshape(2160,3840,3)
small = gg.resize3x3_area(aps4k)  # 原生成脚本已有函数
ldr4k = ref.ldr_prepare(small, bgr_in=True)
~~~

APS有行尾padding时先raw.reshape(h,stride)[:, :w*3]再reshape。原CLI遇APS路径不存在/太短会打印并跳过LDR，仍可能rc0，必须核查产物存在、shape与字节数。不能把4K默认CLI用于720p raw而假称处理成功。

## 4. 整体数据流

~~~mermaid
flowchart LR
  R[Event2D N条16B] --> U[unpack_records]
  U --> K[voxel内时间与ROI过滤]
  K --> W[rint_div_half_even Q12权重]
  W --> V[int64累加 最后clip成CHW int32]
  V --> M[absmax全局M]
  M --> Q[quantize_int8 CHW]
  V --> H[chw_to_hwc]
  Q --> H
  H --> O[HWC bin与manifest]
~~~

~~~mermaid
flowchart LR
  A[raw BGR 2160x3840x3] --> B[gen_from_events stride解包]
  B --> C[显式resize3x3_area]
  C --> D[720x1280x3 BGR]
  P[已有720p BGR] --> L[ldr_prepare]
  D --> L
  L --> F[600x800x3 RGB uint8连续输出]
~~~

| 原阶段/函数 | 输入 | 输出/中间shape与dtype | 大小/RTL对应 |
|---|---|---|---|
| read/unpack | LE bin | N条struct16；x/y:u16,p:u8,t:u64 | 输入16N B；evt_reader |
| voxel内keep | 四个N数组 | K条有效事件，局部坐标/sign int64 | 可变长度，无独立bin；evt_reader |
| rint_div/权重 | dt int64 | uQ/binL/wL/wR向量 | q12_weight |
| np.add.at | 权重/坐标/极性 | (5,600,800) int64 | 19200000B；accum_engine |
| 最后clip/astype | int64体素 | (5,600,800) int32 | 9600000B；scratch |
| absmax | int32体素 | 一个Python int M | absmax_quant |
| quantize_int8 | V及M | (5,600,800) int8 | 2400000B；quant_core |
| chw_to_hwc | CHW | (600,800,5)连续HWC | Q12 9600000B或INT8 2400000B |
| APS raw load | (2160,11520)行字节 | (2160,3840,3) BGR u8 | 24883200B；APS DM/ldr_path |
| resize3x3_area | 4K HWC | (720,1280,3) u8 | 2764800B；ldr_path |
| ldr_prepare | 720p BGR | (600,800,3) RGB u8 | 1440000B；ldr_path |

Python形成完整720p便于学习；RTL可只计算所需ROI行，无须往DDR存完整720p。临时数组还有多个，上表不是CPU峰值内存。硬件整行读/beat对齐开销不能直接用有效ROI大小替代。

## 5. Event2D、切窗与ROI

### 5.1 原读取与拆包

**1. 文件/真实函数：** model/event2d_io.py::read_records, unpack_records。

**2. 作用：** 校验bin长度，将字节解释为16B记录，再拆为独立字段。

**3. 数学公式/规则：** N=bytes/16；x/y/p/t偏移0/2/4/8，小端；pad在5..7，t单位µs。

**4. 原始代码：**

原文件：[event2d_io.py](graduation_project/model/event2d_io.py)，第59行起；以下直接摘录，未改写。

```python
def read_records(path: str) -> np.ndarray:
    raw = np.fromfile(path, dtype=np.uint8)
    if raw.size % REC_BYTES:
        raise ValueError(f"记录流长度 {raw.size} 不是 {REC_BYTES} 的整数倍: {path}")
    return raw.view(REC_DTYPE)
```
原文件：[event2d_io.py](graduation_project/model/event2d_io.py)，第46行起；以下直接摘录，未改写。

```python
def unpack_records(rec: np.ndarray):
    """(N,) 记录 → (x, y, p01, t_us) 并列数组。"""
    rec = np.asarray(rec, dtype=REC_DTYPE)
    return (rec["x"].astype(np.uint16), rec["y"].astype(np.uint16),
            rec["p"].astype(np.uint8), rec["t"].astype(np.uint64))
```

**5. 逐步解释：** 先u8读全文件，检查16倍数，再view为REC_DTYPE；unpack用astype给出确定dtype。不是EVT3解码。pack_records反向构造并把pad清零，write_records连续写入。

**6. 输入输出示例：** 3200000B→200000条；struct.pack("<HHB3xQ",240,60,1,0)为一条16B手算输入。

**7. 中间数据：** (3200000,) u8→(200000,)结构记录→四个(200000,)字段数组；此时不删除事件。

**8. 对应RTL：** evt_reader提取字段，256bit beat可容纳两个16B记录；AXI对齐/余量另外处理。

**9. 边界与注意：** 长度合法不证明内容合法；原函数不检查排序、p集合、坐标/单位，实验额外核查。算法转int64时间，不支持任意超过INT64_MAX的u64；非法p不能靠隐式映射掩盖。

### 5.2 切窗原型与v2分工

**1. 文件/真实函数：** model/window_slicer.py::slice_windows, to_byte_addr, ip_side_filter。

**2. 作用：** CPU定位有序流切片，并模拟IP剔除burst对齐多读的尾记录。

**3. 数学公式/规则：** 半开窗[t0,t0+T)；lo=lower_bound(t0)，hi=lower_bound(t0+T)，count=hi-lo；地址=base+16lo。

**4. 原始代码：**

原文件：[window_slicer.py](graduation_project/model/window_slicer.py)，第32行起；以下直接摘录，未改写。

```python
def slice_windows(t_us, boundaries=None, T_us: int | None = None, t0: int | None = None,
                  n_windows: int | None = None, mode: str = "trigger"):
    """返回 [(start_index, count), ...]（半开区间 [t_start, t_end)）。

    mode="trigger": 给定 boundaries（trigger 时刻列表），窗口为相邻两个沿之间
    mode="grid"   : 给定 t0/T_us/n_windows，窗口为 [t0+kT, t0+(k+1)T)
    """
    t = np.asarray(t_us, dtype=np.int64)
    if mode == "trigger":
        assert boundaries is not None, "trigger 模式需要 boundaries"
        return eio.slice_by_trigger(t, boundaries)
    if mode == "grid":
        assert t0 is not None and T_us and n_windows, "grid 模式需要 t0/T_us/n_windows"
        return eio.slice_by_grid(t, int(t0), int(T_us), int(n_windows))
    raise ValueError(mode)
```
原文件：[window_slicer.py](graduation_project/model/window_slicer.py)，第49行起；以下直接摘录，未改写。

```python
def to_byte_addr(slices, base_addr: int = 0):
    """[(start,count)] → [(byte_addr, count)]，便于直接写寄存器。"""
    return [(int(base_addr) + s * eio.REC_BYTES, int(c)) for s, c in slices]
```
原文件：[window_slicer.py](graduation_project/model/window_slicer.py)，第55行起；以下直接摘录，未改写。

```python
def ip_side_filter(t_us, start_index: int, rec_count: int, t0: int, T_us: int,
                   tail_records: int = 0):
    """模拟 IP：顺序读 rec_count(+对齐余量) 条 → 逐条时间戳过滤。

    返回被保留的全局索引数组。
    """
    t = np.asarray(t_us, dtype=np.int64)
    hi = min(len(t), start_index + rec_count + tail_records)
    idx = np.arange(start_index, hi)
    if idx.size == 0:
        return idx
    tv = t[idx]
    return idx[(tv >= t0) & (tv < t0 + T_us)]
```

**5. 逐步解释：** mode转给eio.slice_by_trigger或slice_by_grid；searchsorted side=left让窗尾事件归下一窗，同µs簇不拆；ip_side_filter再次按时间mask筛选。

**6. 输入输出示例：** 原自检[100,200,200,200,300,401]，边界[0,200,400]→[(0,1),(1,4)]；第三个固定200µs网格窗为(5,1)。

**7. 中间数据：** 时间向量→start/count列表→字节地址/全局索引；原20万条自检检查覆盖、余量、同µs簇与乱序检测。

**8. 对应RTL：** 当前PS给全帧地址/条数和WINDOW_END；IP算t0并默认顺流过滤，可选EVT_SEEK定位。该PS原型不是RTL seek自动转换，voxel也不调用它。

**9. 边界与注意：** searchsorted要求非递减输入，先check_ordered；不自动排序。空窗可0条。grid断言要求n_windows非零。5000/10000是硬件合法T，原通用函数不全面校验非法配置。

原文件：[event2d_io.py](graduation_project/model/event2d_io.py)，第113行起；以下直接摘录，未改写。

```python
def slice_by_grid(t_us: np.ndarray, t0: int, T_us: int, n_windows: int) -> list:
    """按固定时间网格切窗：[t0 + k*T, t0 + (k+1)*T)。"""
    t = np.asarray(t_us, dtype=np.int64)
    out = []
    for k in range(n_windows):
        lo_t, hi_t = t0 + k * T_us, t0 + (k + 1) * T_us
        lo = int(np.searchsorted(t, lo_t, side="left"))
        hi = int(np.searchsorted(t, hi_t, side="left"))
        out.append((lo, hi - lo))
    return out
```
### 5.3 ROI与局部坐标

roi_mask/crop_xy以及voxel内keep使用240<=x<1040、60<=y<660；局部坐标x-240/y-60。voxel内部直接筛选，不调用crop_xy，不能画成不存在的调用链。

实测合成200000→时间窗199989→时间且ROI104303；合成rint使11条t等于10000，上界排除。下一节8条样本中时间保留7条、交集4条；x1040/y59/x239/t10000分别剔除。

## 6. Q12与Voxel累加

### 6.1 整数半偶舍入

**1. 文件/真实函数：** model/preprocess_ref.py::rint_div_half_even。

**2. 作用：** 整数商/余数向最近整数舍入，恰好一半取偶数。

**3. 数学公式/规则：** a=abs(num)，q=floor(a/den)，r=a-qden；2r>den或2r=den且q奇数时加1，再恢复符号。

**4. 原始代码：**

原文件：[preprocess_ref.py](graduation_project/model/preprocess_ref.py)，第25行起；以下直接摘录，未改写。

```python
def rint_div_half_even(num, den: int):
    """向量化 ``round_half_even(num / den)``，den > 0，输入可为负。"""
    num = np.asarray(num, dtype=np.int64)
    den = int(den)
    sign = np.where(num < 0, -1, 1)
    a = np.abs(num)
    q, r = np.divmod(a, den)
    twice = 2 * r
    inc = (twice > den) | ((twice == den) & (q % 2 == 1))
    return (sign * (q + inc)).astype(np.int64)
```

**5. 逐步解释：** 提升int64、保存符号、abs/divmod、比较余数、商条件加1、恢复符号；不用浮点。

**6. 输入输出示例：** 5/2→2，7/2→4，-5/2→-2，-7/2→-4；dt3125/T10000→uQ5120。

**7. 中间数据：** dt1875时num30720000/den10000→q3072/r0；量化127×(-1024)/5120=-25.4→-25。

**8. 对应RTL：** q12_weight用B28系数，quant_core用K38及余数校正，不等于直接综合出Python除法。

**9. 边界与注意：** den>0只在原docstring约定；INT64_MIN取abs不能泛化，本项目受控dt与127×int32安全。

### 6.2 核心原始体素函数

**1. 文件/真实函数：** model/preprocess_ref.py::events_to_voxel_q12。

**2. 作用：** 时间/ROI过滤、局部坐标、极性、五节点Q12权重、累加与最后int32截限。

**3. 数学公式/规则：** $u_Q=round_{even}(dt\cdot16384/T)$；cL=uQ>>12，cR=cL+1，wR=uQ mod4096，wL=4096-wR；$V[c,y,x]=\sum_i s_iw_{i,c}$，p>0时s=+1，否则-1。

**4. 原始代码：**

原文件：[preprocess_ref.py](graduation_project/model/preprocess_ref.py)，第45行起；以下直接摘录，未改写。

```python
def events_to_voxel_q12(x, y, p01, t_us, t0: int, T_us: int,
                        num_bins: int = NUM_BINS, hw=OUT_HW,
                        roi=ROI_DEFAULT, weight_mode: str = "q12"):
    """事件 → Q12 int32 体素（返回 CHW 视图 + 溢出标志）。

    weight_mode:
      * ``"q12"``   —— 硬件口径：先把时间位置四舍五入到 Q12 再取节点与权重
      * ``"float"`` —— 复刻 demo/events2voxel.py：``w_r = rint(frac * 4096)``
    两者的数值结果在绝大多数情况下相同（差异只在边界附近，见 docs/测试用例）。
    """
    h, w = hw
    x = np.asarray(x); y = np.asarray(y)
    t_arr = np.asarray(t_us)
    p01 = np.asarray(p01)

    # ---- 窗口 + ROI 过滤（半开区间 [t0, t0+T)，与 events2voxel.py 及硬件口径一致）
    x0, y0, rw, rh = roi
    keep = (x >= x0) & (x < x0 + rw) & (y >= y0) & (y < y0 + rh) & \
           (t_arr >= int(t0)) & (t_arr < int(t0) + int(T_us))
    xc = x[keep].astype(np.int64) - x0
    yc = y[keep].astype(np.int64) - y0
    pc = np.where(p01[keep] > 0, np.int64(1), np.int64(-1))   # 0/1 → -1/+1

    if weight_mode == "q12":
        tc = t_arr.astype(np.int64)[keep]           # 硬件时间戳为整数微秒
        dt = tc - int(t0)
        u_q12 = rint_div_half_even(dt * (num_bins - 1) * Q12, int(T_us))
        bin_l = u_q12 >> 12
        w_r = u_q12 & (Q12 - 1)
    elif weight_mode == "float":
        tc = t_arr.astype(np.float64)[keep]         # 复刻 demo/events2voxel.py 的浮点时间戳路径
        tn = (num_bins - 1) * (tc - float(t0)) / float(T_us)
        bin_l = np.floor(tn).astype(np.int64)
        w_r = np.rint((tn - bin_l) * Q12).astype(np.int64)
    else:
        raise ValueError(f"unknown weight_mode: {weight_mode}")
    w_l = Q12 - w_r

    vox64 = np.zeros((num_bins, h, w), dtype=np.int64)
    for bins, ws in ((bin_l, w_l), (bin_l + 1, w_r)):
        v = (bins >= 0) & (bins < num_bins)
        np.add.at(vox64, (bins[v], yc[v], xc[v]), pc[v] * ws[v])

    sat = bool((vox64 > INT32_MAX).any() or (vox64 < INT32_MIN).any())
    vox = np.clip(vox64, INT32_MIN, INT32_MAX).astype(np.int32)
    return vox, sat
```

**5. 逐步解释：** keep取时间/空间交集；先升int64再减ROI避免u16下溢；q12模式先计算uQ，权重和4096；CHW int64置零；np.add.at保证重复索引都累加，不能改成花式索引+=；左右节点检查0..4；最后检测越界并clip。float模式先floor连续时间再rint小数权重，是历史路径。

**6. 输入输出示例：** 下表8条手算输入实际保存为outputs/hand_events.bin，128B，t0=0/T10000；调用真实原函数。

**7. 中间数据：** 下表事件使局部(0,0)从[0,0,0,0,0]→[4096,0,0,0,0]→[6144,2048,0,0,0]→[5120,-1024,0,0,0]；右下[0,0,0,2,4094]。M5120、sat=False；INT8分别[127,-25,0,0,0]和[0,0,0,0,102]，独立实现比较一致。

**8. 对应RTL：** evt_reader过滤，q12_weight权重，顶层按band分发accum_engine，后者通过MUX/scratch读改写。

**9. 边界与注意：** 上界t0+T排除；末µs仍落bin3/4；右节点越界忽略。Python可传hw/roi/num_bins须匹配，不证明硬件任意配置。原注释与有效代码的饱和语义不一致，见下方反例。

| # | (x,y,p,tµs) | 结果/贡献 |
|---|---|---|
| 0 | 240,60,1,0 | 保留；bin0+4096 |
| 1 | 240,60,1,1250 | 保留；uQ2048，bin0+2048/bin1+2048 |
| 2 | 240,60,0,1875 | 保留；uQ3072，bin0-1024/bin1-3072 |
| 3 | 1039,659,1,9999 | 保留；uQ16382，右下bin3+2/bin4+4094 |
| 4 | 1040,60,1,5000 | x上界剔除 |
| 5 | 240,60,1,10000 | 时间上界剔除 |
| 6 | 240,59,1,5000 | y下界外剔除 |
| 7 | 239,60,1,5000 | x下界外剔除 |
原注释/manifest称“按事件序int32饱和”，有效代码却是**int64累加后最后clip**。本次同像素/bin先524289个+4096，再一个-4096：Python得到2147483647、sat=True；按RTL逐次sat_add32推导为2147479551，差4096。RTL值是源码语义推导，未仿真。普通非溢出数据匹配不能证明该边界一致。Python np.zeros也没有复现硬件scratch真实清零时序。

## 7. Absmax与INT8

### 7.1 全局尺度

**1. 文件/真实函数：** model/preprocess_ref.py::absmax。

**2. 作用：** 整个五通道体素共享一个最大绝对值M，不逐像素或逐通道。

**3. 数学公式/规则：** $M=\max_{c,y,x}|V[c,y,x]|$；空数组定义0。

**4. 原始代码：**

原文件：[preprocess_ref.py](graduation_project/model/preprocess_ref.py)，第94行起；以下直接摘录，未改写。

```python
def absmax(vox: np.ndarray) -> int:
    """全局 absmax（int32 域，与硬件整数扫描一致）。"""
    return int(np.abs(vox.astype(np.int64)).max()) if vox.size else 0
```

**5. 逐步解释：** 先升int64再abs，避免abs(INT32_MIN)在int32仍为负；max后转Python int。

**6. 输入输出示例：** 手算M5120，合成M10236，gold_4k首窗M45175851。

**7. 中间数据：** INT32_MIN=-2147483648提升后abs为2147483648，可正确表示。

**8. 对应RTL：** absmax_quant先扫描全体素，再量化；必须完成累加才冻结尺度。

**9. 边界与注意：** 全零/空数组返回0；原回归覆盖正向饱和，未证明溢出后抵消与RTL一致。

### 7.2 量化与legacy舍入

**1. 文件/真实函数：** model/preprocess_ref.py::quantize_int8, trunc_div。

**2. 作用：** 按全局M归一化Q12幅值并编码为INT8。

**3. 数学公式/规则：** $q=clip_{[-128,127]}(round_{even}(127V/M))$；legacy=trunc(127V/M+0.5)=trunc_div(2×127×V+M,2M)；M0输出全零。

**4. 原始代码：**

原文件：[preprocess_ref.py](graduation_project/model/preprocess_ref.py)，第99行起；以下直接摘录，未改写。

```python
def quantize_int8(vox: np.ndarray, mode: str = "tie_even"):
    """Q12 int32 体素 → int8 量化码。

    tie_even: ``round_half_even(127 * V / M)``  （硬件默认，FLAGS.bit3 = 0）
    legacy  : ``trunc(127 * V / M + 0.5)`` 向零截断（FLAGS.bit3 = 1，对负值有偏置）
    """
    m = absmax(vox)
    if m == 0:
        return np.zeros(vox.shape, dtype=np.int8), 0
    v64 = vox.astype(np.int64)
    if mode == "tie_even":
        q = rint_div_half_even(127 * v64, m)
    elif mode == "legacy":
        # trunc(127V/M + 0.5) == trunc_div(2*127V + M, 2M)
        q = trunc_div(2 * 127 * v64 + m, 2 * m)
    else:
        raise ValueError(f"unknown mode: {mode}")
    q = np.clip(q, -128, 127).astype(np.int8)
    return q, m
```
原文件：[preprocess_ref.py](graduation_project/model/preprocess_ref.py)，第37行起；以下直接摘录，未改写。

```python
def trunc_div(a, b: int):
    """C 语义的向零截断除法（b > 0）。"""
    a = np.asarray(a, dtype=np.int64)
    sign = np.where(a < 0, -1, 1)
    return (sign * (np.abs(a) // int(b))).astype(np.int64)
```

**5. 逐步解释：** 先求M，走零快路径；V升int64保障乘127；按mode整数舍入；clip再int8。Q12是精度，INT8是全局归一化编码，不能取低8位。

**6. 输入输出示例：** M8192、V±4096→默认64/-64，legacy64/-63；手算M5120，V-1024→-25，4094→102，2→0。

**7. 中间数据：** num127V、商/余数、舍入、clip；正常abs(V)<=M时默认范围[-127,127]。用qM/127只能近似恢复Q12，NPU归一化值约q/127。

**8. 对应RTL：** absmax_quant给M/系数，quant_core用floor(2^38/M)倒数加一次余数校正，含流水线。原check_kq_equiv --data已执行，两档表达式与精确式差异0，不是RTL仿真。

**9. 边界与注意：** INT32_MIN先升int64；M0不除；非法mode在非零路径报错。legacy不是默认舍入失败时的容差；量化clip与体素溢出是不同概念。

## 8. APS预处理

### 8.1 原4K缩放函数确实存在

**1. 文件/真实函数：** model/gen_golden_from_events.py::resize3x3_area。

**2. 作用：** 每通道3×3块缩成一像素，4K→720p；gen_from_events在resize3x3=True时调用。

**3. 数学公式/规则：** $S=\sum_{dy=0}^2\sum_{dx=0}^2 I(3y+dy,3x+dx,c)$；$O=clip_{[0,255]}(\lfloor (S+4)1821/16384\rfloor)$。

**4. 原始代码：**

原文件：[gen_golden_from_events.py](graduation_project/model/gen_golden_from_events.py)，第87行起；以下直接摘录，未改写。

```python
def resize3x3_area(img: np.ndarray) -> np.ndarray:
    r"""3×3 面积平均（APS 4K → DVS 坐标系，等价 cv::resize INTER_AREA）。

    **必须照抄 RTL 的定点公式**（`rtl/rtl/ldr_path.sv:31`，注释称"已全域验证 100% 吻合金标"）：

        out = (Σ9 + 4) * 1821 >> 14

    1821/16384 = 0.111145… ≈ 1/9，但**不是** `sum // 9`，也不是 `round(sum/9)`。
    换成任何"更自然"的写法都会在边界值上差 1，导致 LDR 逐字节比对失败。
    """
    h, w, c = img.shape
    if h % 3 or w % 3:
        raise SystemExit(f"resize3x3 要求宽高都是 3 的倍数，实际 {w}x{h}")
    s = img.astype(np.uint32).reshape(h // 3, 3, w // 3, 3, c).sum(axis=(1, 3))
    out = ((s + 4) * 1821) >> 14
    return np.clip(out, 0, 255).astype(np.uint8)
```

**5. 逐步解释：** 检查h/w是3倍数；升uint32，reshape拆出两个3轴；sum，再乘法/移位、clip/u8；本机sum可提升更宽无符号整数；每通道独立，无gamma。

**6. 输入输出示例：** 九点10,20,…90，S450→50；全255时S2295→255；单点5其余0→1，直接S//9则0。

**7. 中间数据：** 4K24883200B→720p2764800B；S最大2295至少12bit；输出仍BGR。

**8. 对应RTL：** ldr_path.sv:219–221的rz_y0/1/2有效式相同。合法S0..2295内Pythonclip与RTL8bit截位一致，本次2296点差异0。

**9. 边界与注意：** 原docstring说固定式不等于round(S/9)，但本次穷举全部合法九点UINT8之和，与(S+4)//9全部一致。倒数非精确1/9不代表有限域输出必有差异；不推广到任意位宽。直接S//9不同。非3倍数尺寸SystemExit；未验证所有OpenCV版本/比例。

### 8.2 ldr_prepare只有裁剪与色序

**1. 文件/真实函数：** model/preprocess_ref.py::ldr_prepare。

**2. 作用：** 对已在目标坐标系的图像裁剪ROI，按bgr_in将BGR转RGB，保证uint8连续。

**3. 数学公式/规则：** src[60:660,240:1040,:]，RGB=BGR[...,::-1]；无resize/gamma。

**4. 原始代码：**

原文件：[preprocess_ref.py](graduation_project/model/preprocess_ref.py)，第125行起；以下直接摘录，未改写。

```python
def ldr_prepare(rgb_hwc: np.ndarray, roi=ROI_DEFAULT, bgr_in: bool = True) -> np.ndarray:
    """APS 帧 → LDR 张量（无 gamma，仅中心 ROI 裁剪 + 颜色顺序重排 + uint8）。"""
    x0, y0, w, h = roi
    src = np.asarray(rgb_hwc)
    crop = src[y0:y0 + h, x0:x0 + w, :]
    if bgr_in:
        crop = crop[..., ::-1]                     # BGR → RGB
    return np.ascontiguousarray(crop.astype(np.uint8, copy=False))
```

**5. 逐步解释：** 拆ROI，asarray，切片，按开关反通道，astype/contiguous；原生成器先解stride/resize再调用。直接传4K会裁错坐标系，不主动报忘记resize。

**6. 输入输出示例：** BGR[10,20,30]→RGB[30,20,10]；输出首像素对应4K原图从(720,180)起3×3块。

**7. 中间数据：** 720p BGR→600×800 BGR切片→反通道视图→连续RGB，1440000B；负stride使contiguous很重要。

**8. 对应RTL：** ldr_path兼做行读取、resize、ROI、换色；软件由加载器和两个函数分担。

**9. 边界与注意：** 原函数不完整校验shape/ROI/dtype，越界可能静默变小；astype(u8)不是通用饱和。缺APS不能复制别帧冒充六窗原输入；case2实验显式借用gold_4k已知APS。

## 9. 布局与输出

**1. 文件/真实函数：** model/preprocess_ref.py::chw_to_hwc。

**2. 作用：** CHW计算数组→DDR/TB要求的HWC行优先连续数组。

**3. 数学公式/规则：** index=(y×800+x)×5+c；Q12偏移4index，INT8偏移index；LDR为(y×800+x)×3+c。

**4. 原始代码：**

原文件：[preprocess_ref.py](graduation_project/model/preprocess_ref.py)，第120行起；以下直接摘录，未改写。

```python
def chw_to_hwc(vox: np.ndarray) -> np.ndarray:
    return np.ascontiguousarray(np.transpose(vox, (1, 2, 0)))
```

**5. 逐步解释：** transpose改变轴/stride，ascontiguousarray按新序布局；reshape不能代替transpose。

**6. 输入输出示例：** CHW[2,40,60]→HWC[40,60,2]，index160302，Q12字节偏移641208。

**7. 中间数据：** 元素数/dtype不变；HWC连续stride=(800×5×itemsize,5×itemsize,itemsize)。

**8. 对应RTL：** accum_engine地址及量化输出遵守HWC合同；DDR只有字节没有轴名。

**9. 边界与注意：** 假设三轴；bin不含shape/dtype头。本机小端与LE一致，跨大端须显式转<i4；单字节无端序。.npy有头，不能当DDR原始镜像。

| 数据/文件 | Shape | Dtype/布局 | 实测字节 |
|---|---|---|---|
| APS4K | 2160×3840×3 | u1 BGR HWC stride11520 | 24883200 |
| APS720p | 720×1280×3 | u1 BGR HWC stride3840 | 2764800 |
| voxel_q12_hwc.bin | 600×800×5 | <i4 Q12 HWC | 9600000 |
| event_int8_hwc.bin | 600×800×5 | i1 HWC | 2400000 |
| ldr_uint8_hwc.bin | 600×800×3 | u1 RGB HWC | 1440000 |
大小用十进制B/MB，不与MiB混用。layout=delivery改名golden_voxel.int32、golden_event.int8、ldr/frame0_ldr.rgb。旧Golden的LDR名是ldr_golden_0000.bin，比较器显式配对。NPU还需外部运行时导入张量，本次未执行推理。

~~~python
v = np.fromfile('experiments/03_python/outputs/gold_4k/voxel_q12_hwc.bin',dtype='<i4')
assert v.size == 600*800*5
v = v.reshape(600,800,5)
q = np.fromfile('experiments/03_python/outputs/gold_4k/event_int8_hwc.bin',dtype='i1').reshape(600,800,5)
assert v.nbytes == 9600000 and q.nbytes == 2400000
~~~

## 10. 正式运行原项目

### 10.1 完整命令和运行账本

§2三条实验命令会执行下面所有原入口。先设根目录/编码；720p五幅APS在驱动中直接调用原ldr_prepare，没有虚构--aps-wh CLI参数。耗时是wall-clock秒，含进程启动/I/O，不是FPGA周期；rc0须结合产物/比较。

| 实际原入口调用 | 耗时s | rc | 结果解释 | stdout/stderr |
|---|---|---|---|---|
| regression | 1.706448 | 0 | 9/9 PASS | [日志](experiments/03_python/logs/regression.log) |
| window_slicer | 1.260956 | 0 | ALL PASS | [日志](experiments/03_python/logs/window_slicer.log) |
| generator_self_check | 3.024257 | 0 | SELF_CHECK_PASS | [日志](experiments/03_python/logs/generator_self_check.log) |
| synth_cli | 2.68896 | 0 | 执行成功；逐元素见§13 | [日志](experiments/03_python/logs/synth_cli.log) |
| synth_repeat | 2.115174 | 0 | 执行成功；逐元素见§13 | [日志](experiments/03_python/logs/synth_repeat.log) |
| demo_check | 2.033065 | 1 | SKIP：外部demo缺失，rc1 | [日志](experiments/03_python/logs/demo_check.log) |
| small_generator | 0.6706 | 0 | 执行成功；逐元素见§13 | [日志](experiments/03_python/logs/small_generator.log) |
| case_out_golden | 2.354894 | 0 | 执行成功；逐元素见§13 | [日志](experiments/03_python/logs/case_out_golden.log) |
| case_out_golden_small | 2.423903 | 0 | 执行成功；逐元素见§13 | [日志](experiments/03_python/logs/case_out_golden_small.log) |
| case_gold_4k | 4.903815 | 0 | 执行成功；逐元素见§13 | [日志](experiments/03_python/logs/case_gold_4k.log) |
| case_gold_4k_c3 | 5.002096 | 0 | 执行成功；逐元素见§13 | [日志](experiments/03_python/logs/case_gold_4k_c3.log) |
| case_frame1_w0 | 3.539335 | 0 | 执行成功；逐元素见§13 | [日志](experiments/03_python/logs/case_frame1_w0.log) |
| case_frame1_w3 | 3.973488 | 0 | 执行成功；逐元素见§13 | [日志](experiments/03_python/logs/case_frame1_w3.log) |
| case_frame1_w6 | 4.59762 | 0 | 执行成功；逐元素见§13 | [日志](experiments/03_python/logs/case_frame1_w6.log) |
| case_frame_w0 | 4.487685 | 0 | 执行成功；逐元素见§13 | [日志](experiments/03_python/logs/case_frame_w0.log) |
| case_frame_w1 | 3.515993 | 0 | 执行成功；逐元素见§13 | [日志](experiments/03_python/logs/case_frame_w1.log) |
| case_frame_w6 | 1.900663 | 0 | 执行成功；逐元素见§13 | [日志](experiments/03_python/logs/case_frame_w6.log) |
| original_quant_checker | 1.110963 | 0 | 执行成功；逐元素见§13 | [日志](experiments/03_python/logs/original_quant_checker.log) |
| case2_configured | 2.175745 | 0 | 执行成功；逐元素见§13 | [日志](experiments/03_python/logs/case2_configured.log) |
| case3_configured | 2.10747 | 0 | 文字floor式导致1µs配置差；比较FAIL | [日志](experiments/03_python/logs/case3_document_formula.log) |
| case3_configured | 2.057578 | 0 | 执行成功；逐元素见§13 | [日志](experiments/03_python/logs/case3_configured.log) |

<details>
<summary>展开全部实际命令，每行从仓库根目录执行</summary>

~~~powershell
python -B graduation_project/model/regression.py
python -B graduation_project/model/window_slicer.py --selftest
python -B graduation_project/model/gen_golden_from_events.py --self-check
python -B graduation_project/model/gen_golden.py --out experiments/03_python/outputs/synth --n 200000 --seed 0 --T-us 10000
python -B graduation_project/model/gen_golden.py --out experiments/03_python/outputs/synth_repeat --n 200000 --seed 0 --T-us 10000
python -B graduation_project/model/gen_golden.py --out experiments/03_python/outputs/demo_probe --n 16 --check-demo
python -B graduation_project/tools/gen_evt_small.py experiments/03_python/outputs/evt_small_512.bin 512
python -B graduation_project/model/gen_golden_from_events.py --events graduation_project/test_data/out_golden/events_event2d.bin --out experiments/03_python/outputs/from_existing_synth --t0 0 --T-us 10000
python -B graduation_project/model/gen_golden_from_events.py --events graduation_project/test_data/out_golden_small/events_event2d.bin --out experiments/03_python/outputs/out_golden_small --t0 0 --T-us 10000
python -B graduation_project/model/gen_golden_from_events.py --events graduation_project/test_data/gold_4k/events_event2d.bin --out experiments/03_python/outputs/gold_4k --t0 2786335 --T-us 10000 --aps-bgr graduation_project/test_data/gold_4k/aps_frame_0000.bin --resize3x3
python -B graduation_project/model/gen_golden_from_events.py --events graduation_project/test_data/gold_4k_c3/events_event2d.bin --out experiments/03_python/outputs/gold_4k_c3 --t0 2786335 --T-us 10000 --aps-bgr graduation_project/test_data/gold_4k_c3/aps_frame_0000.bin --resize3x3
python -B graduation_project/model/gen_golden_from_events.py --events graduation_project/test_data/out_golden_real/frame1_w0/events_event2d.bin --out experiments/03_python/outputs/frame1_w0 --t0 2915303 --T-us 10000
python -B graduation_project/model/gen_golden_from_events.py --events graduation_project/test_data/out_golden_real/frame1_w3/events_event2d.bin --out experiments/03_python/outputs/frame1_w3 --t0 2945303 --T-us 10000
python -B graduation_project/model/gen_golden_from_events.py --events graduation_project/test_data/out_golden_real/frame1_w6/events_event2d.bin --out experiments/03_python/outputs/frame1_w6 --t0 2975303 --T-us 10000
python -B graduation_project/model/gen_golden_from_events.py --events graduation_project/test_data/out_golden_real/frame_w0/events_event2d.bin --out experiments/03_python/outputs/frame_w0 --t0 2786335 --T-us 10000
python -B graduation_project/model/gen_golden_from_events.py --events graduation_project/test_data/out_golden_real/frame_w1/events_event2d.bin --out experiments/03_python/outputs/frame_w1 --t0 2796335 --T-us 10000
python -B graduation_project/model/gen_golden_from_events.py --events graduation_project/test_data/out_golden_real/frame_w6/events_event2d.bin --out experiments/03_python/outputs/frame_w6 --t0 2846335 --T-us 10000
python -B graduation_project/tools/check_kq_equiv.py --data experiments/03_python/outputs/gold_4k/voxel_q12_hwc.bin experiments/03_python/outputs/gold_4k/event_int8_hwc.bin
python -B graduation_project/model/gen_golden_from_events.py --events experiments/03_python/outputs/case2_first97532.bin --out experiments/03_python/outputs/case2_configured --t0 2796335 --T-us 10000 --aps-bgr graduation_project/test_data/gold_4k/aps_frame_0000.bin --resize3x3
python -B graduation_project/model/gen_golden_from_events.py --events experiments/03_python/outputs/case3_hot_filtered.bin --out experiments/03_python/outputs/case3_configured --t0 2831374 --T-us 10000 --aps-bgr graduation_project/test_data/gold_4k_c3/aps_frame_0000.bin --resize3x3
python -B graduation_project/model/gen_golden_from_events.py --events experiments/03_python/outputs/case3_hot_filtered.bin --out experiments/03_python/outputs/case3_configured --t0 2831373 --T-us 10000 --aps-bgr graduation_project/test_data/gold_4k_c3/aps_frame_0000.bin --resize3x3
~~~

case3文字式是保留的失败探针；随后正确RTL公式重新生成最终case3_configured，两个日志分别保留。所有新文件均在实验目录，不覆盖原test_data。

</details>

### 10.2 输入与中间统计

| 组/首轮配置 | 记录数/输入B | t0/Tµs | 窗内条数 | 窗且ROI条数 | 全局M | sat |
|---|---|---|---|---|---|---|
| out_golden | 200000/3200000 | 0/10000 | 199989 | 104303 | 10236 | False |
| out_golden_small | 512/8192 | 0/10000 | 512 | 512 | 4096 | False |
| gold_4k | 649764/10396224 | 2786335/10000 | 96996 | 48562 | 45175851 | False |
| gold_4k_c3 | 649764/10396224 | 2786335/10000 | 96996 | 48562 | 45175851 | False |
| frame1_w0 | 657154/10514464 | 2915303/10000 | 98068 | 38310 | 26893630 | False |
| frame1_w3 | 657154/10514464 | 2945303/10000 | 98076 | 38244 | 26893880 | False |
| frame1_w6 | 657154/10514464 | 2975303/10000 | 68671 | 27053 | 26651694 | False |
| frame_w0 | 649764/10396224 | 2786335/10000 | 96996 | 48562 | 45175851 | False |
| frame_w1 | 649764/10396224 | 2796335/10000 | 97019 | 48514 | 45212976 | False |
| frame_w6 | 649764/10396224 | 2846335/10000 | 67907 | 33978 | 45073325 | False |
所有现存事件检查为非递减、p0/1、坐标在1280×720；详细极值在results.json。六窗实际为649764/657154条完整流。Q12/INT8输出固定9600000/2400000B，有APS组LDR1440000B；原write_bin manifest记录shape/dtype/bytes/hash。small原目录无Q12/INT8 Golden，本次新生成不算与旧Golden通过。

### 10.3 确定性与限制

n200000/seed0/T10000重复生成两次，events、Q12、INT8、manifest、SHA256SUMS全hash一致，见results.json的determinism。只证明本次版本/配置，不推广到所有平台/NumPy版本。

缺失：外部demo、六窗APS/LDR、format_info/原采集与配对资料、外部NPU模型/运行时。未执行相机采集、外部BMP全链、RTL仿真、综合实现、上板或NPU。旧报告的板级ms不能当本次Python耗时。

## 11. 中间结果可视化

[plot_results.py](experiments/03_python/scripts/plot_results.py)读取实际输入/本次输出绘图；[figure_metadata.json](experiments/03_python/outputs/figure_metadata.json)保存元数据。显示缩放不改变比对数值，signed数组未直接当UINT8。

### 11.1 输入、极性、时间与ROI

![DVS输入极性时间与ROI](experiments/03_python/images/01_dvs_input.png)

阶段：原始/筛选。来源out_golden/events_event2d.bin，shape(200000,)，Event2D结构dtype。上左空间及红ROI，上中蓝p0负事件，上右红p1正事件；下左全量t直方图，下中200000/199989/104303计数，下右ROI局部坐标。空间每13条取一点，坐标不归一化；计数/直方图全量。对应read_records、roi_mask及voxel内keep。

### 11.2 全帧时间窗

![全帧与窗内时间](experiments/03_python/images/02_window.png)

来源out_golden_real/frame_w1/events_event2d.bin，shape(649764,)、同Event2D dtype。左t减文件最小t，橙区[2796335,2806335)；右窗内97019条t减t0。全量计数无幅值归一化；对应原时间mask。这是全帧配置，区别于case2前97532条。

### 11.3 五节点Q12与INT8

![五节点Q12及INT8](experiments/03_python/images/03_bins_q12_int8.png)

来源outputs/from_existing_synth的voxel/event，shape均600×800×5，int32/int8。为便于观察稀疏事件，每8×8空间块选Q12绝对值最大的有符号样本，显示为每bin75×100；下排取同一原始像素的INT8。上排共用色限±10236，下排±127，蓝负/白零/红正。不逐通道归一化，不改用于比较的完整数组。对应原voxel/quantize/chw_to_hwc与绘图中的显示采样。

### 11.4 量化直方图

![量化前后直方图](experiments/03_python/images/04_quant_hist.png)

同上两个数组，全部2400000元素含零；横轴实际Q12整数/有符号INT8，纵轴计数log显示，不归一化数值。对应原量化与np.histogram。

### 11.5 APS取整有限域

![缩放取整表达式](experiments/03_python/images/05_resize_rounding.png)

来源合法九点和0..2295共2296个uint64值，不是相机照片。固定式减(S+4)//9为0，无归一化；对应原resize/ldr_path有效式。表达式检查，非RTL仿真。

### 11.6 APS原图、缩放、ROI和色序

![APS完整预处理](experiments/03_python/images/06_aps_pipeline.png)

来源gold_4k/aps_frame_0000.bin及本次输出；2160×3840×3→720×1280×3→600×800×3，均uint8。上左BGR先换RGB正确显示，上中黄框ROI，上右裁剪正确显示；下左故意把BGR当RGB解释色序，下中最终RGB。按0..255显示，无gamma/数值归一化，渲染缩小用于排版。对应原resize3x3_area/ldr_prepare，照片不作为采集证明。

## 12. 独立教学实验

旧03完整教学代码保留在 [legacy_teaching.py](experiments/03_python/scripts/legacy_teaching.py)，从主文移到辅助源码，解析/半偶/窗/ROI/软分配/量化/缩放/布局知识仍保留。主文函数片段均直接摘自原model。

reproduce.py的teaching_voxel/teaching_quant另以标量循环独立实现HWC计算，struct.iter_unpack交叉解析512条输入，没有替换原算法或拿教学PASS冒充原回归。

| 实现类型 | 文件/角色 | 边界 |
|---|---|---|
| 原参考 | graduation_project/model | 主要执行对象，行为未改 |
| 独立教学 | legacy_teaching.py和标量函数 | 小样本/512条交叉比较 |
| 补充配置适配 | check_additional.py | 原Python不支持center/热点，先配输入再调用原模型 |
| RTL | graduation_project/rtl | 本次读源码、表达式检查，未仿真 |
| 实际结果 | outputs/logs | 命令、环境、耗时、差异 |

旧教学voxel溢出抛异常，新独立voxel选择原Python最后clip，RTL逐次饱和；旧p按最低位、原p>0，比较只在已检查p0/1域。旧resize用(S+4)//9，合法UINT8域已证明与原固定式一致，不假称旧代码调用了原函数。

| 辅助比较 | 元素/样本数 | 差异元素 | 最大误差 | 结果 |
|---|---|---|---|---|
| struct解析 | 512 | 0 | 0 | PASS |
| 新独立voxel | 2400000 | 0 | 0 | PASS |
| 新独立quant | 2400000 | 0 | 0 | PASS |
| 新独立hand | 2400000 | 0 | 0 | PASS |
| 新独立resize | 2764800 | 0 | 0 | PASS |
| 保留旧教学read | 512 | 0 | 0 | PASS |
| 保留旧教学voxel | 2400000 | 0 | 0 | PASS |
| 保留旧教学quant | 2400000 | 0 | 0 | PASS |
| 保留旧教学ldr | 1440000 | 0 | 0 | PASS |
上表只验证指定数组，不证明AXI/MIG/CDC时序。原CLI/回归证据另见§10。

## 13. Golden比较与配置诊断

### 13.1 方法与通过标准

Golden绑定输入hash、记录范围、窗口/ROI、center/热点、resize/色序、量化模式和布局。合成由gen_golden，已有Event2D由gen_from_events生成；历史部分APS来自外部交付包。不能覆盖旧Golden后再证明自己一致。

主TB以及axiram/vip变体加载DDR后比较Q12/Event/LDR字节；ACCEPTED/M为辅助期望。无定义容差就按bit-exact；sat=True不自动允许任意差异。

~~~python
# shape/dtype先核对；差值先升int64防止int8溢出
bad = actual != expected
count = int(bad.sum())
err = np.abs(actual.astype(np.int64)-expected.astype(np.int64))
max_error = int(err.max()) if err.size else 0
first = tuple(np.argwhere(bad)[0]) if bad.any() else None
print(count,max_error,first)
~~~

### 13.2 首轮按现存文件全量重算

以下保留原配置探针，缺失对象不算PASS。Q12/INT8为HWC600×800×5，LDR600×800×3，M为标量。

| 组/配置 | 对象 | Shape | Dtype | 差异元素数 | 最大误差 | 结果 |
|---|---|---|---|---|---|---|
| out_golden | voxel_q12_hwc.bin | [600, 800, 5] | int32 | 0 | 0 | PASS |
| out_golden | event_int8_hwc.bin | [600, 800, 5] | int8 | 0 | 0 | PASS |
| out_golden | ldr_golden_0000.bin | [600, 800, 3] | uint8 | 0 | 0 | PASS |
| out_golden | ldr_golden_0001.bin | [600, 800, 3] | uint8 | 0 | 0 | PASS |
| out_golden | ldr_golden_0002.bin | [600, 800, 3] | uint8 | 0 | 0 | PASS |
| out_golden | ldr_golden_0003.bin | [600, 800, 3] | uint8 | 0 | 0 | PASS |
| out_golden | ldr_golden_0004.bin | [600, 800, 3] | uint8 | 0 | 0 | PASS |
| out_golden | manifest_absmax | [] | int64 | 0 | 0 | PASS |
| gold_4k | voxel_q12_hwc.bin | [600, 800, 5] | int32 | 0 | 0 | PASS |
| gold_4k | event_int8_hwc.bin | [600, 800, 5] | int8 | 0 | 0 | PASS |
| gold_4k | ldr_golden_0000.bin | [600, 800, 3] | uint8 | 0 | 0 | PASS |
| gold_4k_c3 | voxel_q12_hwc.bin | [600, 800, 5] | int32 | 15809 | 45175851 | FAIL |
| gold_4k_c3 | event_int8_hwc.bin | [600, 800, 5] | int8 | 7924 | 127 | FAIL |
| gold_4k_c3 | ldr_golden_0000.bin | [600, 800, 3] | uint8 | 0 | 0 | PASS |
| frame1_w0 | voxel_q12_hwc.bin | [600, 800, 5] | int32 | 0 | 0 | PASS |
| frame1_w0 | event_int8_hwc.bin | [600, 800, 5] | int8 | 0 | 0 | PASS |
| frame1_w0 | manifest_absmax | [] | int64 | 0 | 0 | PASS |
| frame1_w3 | voxel_q12_hwc.bin | [600, 800, 5] | int32 | 0 | 0 | PASS |
| frame1_w3 | event_int8_hwc.bin | [600, 800, 5] | int8 | 0 | 0 | PASS |
| frame1_w3 | manifest_absmax | [] | int64 | 0 | 0 | PASS |
| frame1_w6 | voxel_q12_hwc.bin | [600, 800, 5] | int32 | 0 | 0 | PASS |
| frame1_w6 | event_int8_hwc.bin | [600, 800, 5] | int8 | 0 | 0 | PASS |
| frame1_w6 | manifest_absmax | [] | int64 | 0 | 0 | PASS |
| frame_w0 | voxel_q12_hwc.bin | [600, 800, 5] | int32 | 0 | 0 | PASS |
| frame_w0 | event_int8_hwc.bin | [600, 800, 5] | int8 | 0 | 0 | PASS |
| frame_w0 | manifest_absmax | [] | int64 | 0 | 0 | PASS |
| frame_w1 | voxel_q12_hwc.bin | [600, 800, 5] | int32 | 7997 | 45212976 | FAIL |
| frame_w1 | event_int8_hwc.bin | [600, 800, 5] | int8 | 31 | 127 | FAIL |
| frame_w1 | manifest_absmax | [] | int64 | 0 | 0 | PASS |
| frame_w6 | voxel_q12_hwc.bin | [600, 800, 5] | int32 | 0 | 0 | PASS |
| frame_w6 | event_int8_hwc.bin | [600, 800, 5] | int8 | 0 | 0 | PASS |
| frame_w6 | manifest_absmax | [] | int64 | 0 | 0 | PASS |

首个失败位置，索引为HWC：

| 组 | 对象 | 首差异[y,x,c] | 本次值 | Golden值 |
|---|---|---|---|---|
| gold_4k_c3 | voxel_q12_hwc.bin | [0, 42, 0] | 0 | 2130 |
| gold_4k_c3 | event_int8_hwc.bin | [0, 42, 0] | 0 | 46 |
| frame_w1 | voxel_q12_hwc.bin | [0, 18, 2] | -1768 | 0 |
| frame_w1 | event_int8_hwc.bin | [4, 560, 0] | 0 | -1 |
### 13.3 case2的记录范围

交付说明《测试流程_软件侧_20261028》§6明确case2只读前97532条，再按[2796335,2806335)过滤，保留270条/M988750。frame_w1实际两份tensor hash也与交付case2相同，却与旧manifest的全窗48514/M45212976不一致。

本次复制前缀到outputs/case2_first97532.bin，调用原生成器，Q12/INT8逐元素差异0。三路参考在case2_configured，APS显式借用gold_4k已知输入，不假称六窗原目录存在配对APS。

### 13.4 case3中心窗、热点与1µs差异

交付说明给EXP_END2853339、FRAME_SPAN33931、FLAGS0x66、HOT_EN1、HOT0=0x005F0041。当前RTL有效式：

~~~systemverilog
// efhi_preprocess_top.sv:592-594
assign exp_center = exp_end_r - 64'((frame_span_r + 32'd1) >> 1);
assign win_end_eff = flags[6] ? (exp_center + 64'(window_us >> 1)) : window_end;
~~~

center2836373，t0=2831373，窗尾2841373。热点ROI局部(65,95)，传感器(305,155)。原Python不支持center/HOT_EN，独立适配器只计算参数/过滤热点，把副本交给原核心算法。

《给软件_golden生成说明》§5.2文字式exp_end-frame_span//2算出center2836374，与该文数值例子及RTL差1µs。实际运行该文字式：accepted4402/M5899，Q12差7724/max4094，INT8差362/max88；首Q12(0,42,0)本次2132/Golden2130。失败日志保存，原文档/RTL未改。

按RTL式准备配置后的实测：

| 参数/统计 | 实测 |
|---|---|
| center | 2836373 |
| t0 | 2831373 |
| T_us | 10000 |
| input_records | 649764 |
| filtered_records | 354876 |
| hot_local | [65, 95] |
| hot_sensor | [305, 155] |
| events_total | 354876 |
| events_kept | 4400 |
| absmax | 5894 |
| saturated | False |
| t0_us | 2831373 |
| T_us | 10000 |
| t_min_us | 2786335 |
| t_max_us | 2853338 |

| 正确case3对象 | Shape | Dtype | 差异数 | 最大误差 | 结果 |
|---|---|---|---|---|---|
| voxel_q12_hwc.bin | [600, 800, 5] | int32 | 0 | 0 | PASS |
| event_int8_hwc.bin | [600, 800, 5] | int8 | 0 | 0 | PASS |
| ldr_golden_0000.bin | [600, 800, 3] | uint8 | 0 | 0 | PASS |
04若验证原RTL HOT_EN，须仍送未过滤全帧并配置热点寄存器；软件副本只为准备参考，其输入条数/DROPPED不能当作原全帧硬件统计。配置适配明确区别于原Python内置功能。

### 13.5 清单完整性与验证覆盖

六窗manifest事件条目仍为旧切片，实际变完整流，bytes/hash不符；frame_w1两份tensor与清单SHA也不符。六窗APS/LDR共12项缺失；windows.json还含负数events_window，不能沿用作权威计数。每个manifest条目审计在results.json的manifest_audit。

完整事件hash与source字段相符，首轮差异可由材料/配置混用解释；不未经证据断言算法错误或文件损坏。case2/case3已通过交付配置定位，旧六窗metadata本次不修改。

| 验证层 | 本次结论 |
|---|---|
| 原回归/切窗/生成器自检 | 已执行通过 |
| 合成Q12/INT8、五幅720p LDR、4K LDR | 逐元素一致 |
| 六窗按全帧窗口 | 五窗一致；frame_w1旧Golden不一致 |
| case2前缀配置 | Q12/INT8一致，accepted270/M988750 |
| case3中心/热点适配 | 三路一致；文字floor式探针失败保留 |
| 六窗原配对APS/LDR | 缺失，未执行该配对验证 |
| 外部demo | SKIP，rc1 |
| Q12/APS/量化RTL表达式 | CPU核查有效式，不是RTL仿真 |
| RTL端到端/综合/上板/NPU | 未执行 |

## 14. Python与RTL功能地图

| 功能 | Python文件 | 函数/位置 | RTL文件 | 模块/边界 |
|---|---|---|---|---|
| Event2D | event2d_io.py | read_records/unpack_records | evt_reader.sv | evt_reader |
| 窗口定位 | event2d_io/window_slicer.py | slice_by_grid/trigger、slice_windows | evt_reader.sv | EVT_SEEK可选；默认顺流 |
| t0/center | 生成器参数，原无center | gen_from_events(t0)，独立适配 | efhi_preprocess_top.sv | 窗终点-T；中心窗奇数跨度向上半分 |
| ROI/局部坐标 | preprocess_ref.py | voxel内keep/xc/yc | evt_reader.sv | evt_reader |
| 热点 | 原无内置 | 独立输入预过滤 | evt_reader.sv | HOT_EN/HOT0 |
| Q12 | preprocess_ref.py | rint_div_half_even/voxel | q12_weight.sv | B28 |
| Voxel | preprocess_ref.py | np.add.at+最后clip | accum_engine.sv | 逐次sat_add32 |
| Scratch清零 | preprocess_ref.py | np.zeros | scratch_clear.sv | 真实DDR零写 |
| M | preprocess_ref.py | absmax | absmax_quant.sv | 全局扫描 |
| INT8 | preprocess_ref.py | quantize_int8/trunc_div | quant_core.sv | K38+余数校正 |
| APS缩放 | gen_golden_from_events.py | resize3x3_area | ldr_path.sv | 3×3整数式 |
| APS裁剪/色序 | preprocess_ref.py | ldr_prepare | ldr_path.sv | ROI/BGR-RGB |
| HWC | preprocess_ref.py | chw_to_hwc | accum_engine/absmax_quant/ldr_path.sv | 地址/输出序 |

没有直接一对一数学函数的硬件：AXI仲裁/outstanding、DataMover/DMA流、MIG、CDC FIFO、控制寄存器/校验、顶层状态机、abort/drain、irq、内存事务完成/所有权。它们保证在正确地址/时刻计算。scratch_channel只实现独立SCAN/CLEAR，不是现有完整SC RMW通路。

一次数组+=可能需要evt_reader、权重、累加引擎、MUX、UI桥、MIG/DDR协作；04再深入握手/状态机/周期，本章先固定数值和布局合同。

## 15. 交付索引

| 内容 | 位置 |
|---|---|
| 原CLI、审计、独立小实现 | [reproduce.py](experiments/03_python/scripts/reproduce.py) |
| 案例配置、原量化检查、旧教学比较 | [check_additional.py](experiments/03_python/scripts/check_additional.py) |
| 绘图与元数据 | [plot_results.py](experiments/03_python/scripts/plot_results.py)、[figure_metadata.json](experiments/03_python/outputs/figure_metadata.json) |
| 保留旧教学实现 | [legacy_teaching.py](experiments/03_python/scripts/legacy_teaching.py) |
| 环境/命令/耗时/统计/比较 | [results.json](experiments/03_python/outputs/results.json)、[additional_results.json](experiments/03_python/outputs/additional_results.json) |
| 数据/原工程清单 | [data_inventory.json](experiments/03_python/outputs/data_inventory.json)、[source_inventory.json](experiments/03_python/outputs/source_inventory.json) |
| stdout/stderr | experiments/03_python/logs/*.log |
| 新bin/manifest | experiments/03_python/outputs/各组名 |
| 04输入/配置/hash基线 | [baseline_04.json](experiments/03_python/outputs/baseline_04.json) |
| 文件保护/文档检查 | [validation.json](experiments/03_python/logs/validation.json) |

## 本章总结

围绕原函数完成读取、筛选、Q12、M/INT8、APS缩放/裁剪/色序及HWC的实际复现。两组首轮差异找到可重复配置解释；保留清单过期、APS缺失、center文字式错误及溢出模型差异等边界。

## 本章学习验收

- [ ] 能解释Python与RTL及项目无自动转换流程。
- [ ] 能找到/加载DVS和APS，说明shape/dtype/字节/端序/布局。
- [ ] 能独立运行原回归、切窗和生成器，并读日志。
- [ ] 能手算8条事件、M5120和最终INT8。
- [ ] 能解释半偶/legacy、INT32_MIN和溢出反向抵消差异。
- [ ] 能区分ldr_prepare与resize3x3_area及精确取整式。
- [ ] 能查看signed中间图、APS ROI与色序。
- [ ] 能报告首差异并解释case2前缀/case3中心热点。
- [ ] 能区分hash完整性、算法比较、RTL仿真与上板。
- [ ] 已核对下一阶段基线的输入/配置/hash。

勾选留给学习者自测，不代替本人理解；机器执行状态以§10/§13及JSON为准。

## 下一阶段

具备进入 04_RTL模块原理与功能仿真.md 的软件参考条件：先用已通过的合成集，再使用明确配置的case1/case2/case3。04尚未创建，本次未仿真；先补齐所选TB依赖，统一WIN_IDX/宏/LDR_FRAME/Golden，溢出反例单列预期。

尚不具备完整相机到NPU系统复现完成的证据。采集配对资料、APS、板级wrapper/厂商IP缺项在02列明，后续阶段解决。

## 参考资料

- [原参考模型](graduation_project/model/preprocess_ref.py)、[Event2D](graduation_project/model/event2d_io.py)、[切窗](graduation_project/model/window_slicer.py)、[原回归](graduation_project/model/regression.py)。
- [合成生成器](graduation_project/model/gen_golden.py)、[已有事件/4K生成器](graduation_project/model/gen_golden_from_events.py)、[原量化表达式检查](graduation_project/tools/check_kq_equiv.py)。
- [v2需求](graduation_project/docs/需求基线与预算_v2.md)、[软件交付流程](graduation_project/docs/测试流程_软件侧_20261028.md)、[Golden说明](graduation_project/docs/给软件_golden生成说明.md)（center文字式差异见本章）。
- [顶层](graduation_project/rtl/efhi_preprocess_top.sv)、[Q12](graduation_project/rtl/q12_weight.sv)、[量化](graduation_project/rtl/quant_core.sv)、[APS](graduation_project/rtl/ldr_path.sv)、[累加](graduation_project/rtl/accum_engine.sv)、[主TB](graduation_project/sim/tb_efhi_preprocess.sv)。
- [历史浮点体素](graduation_project/references/requirements/预处理流程说明/events2voxel.py)、[历史应用背景](graduation_project/references/requirements/预处理流程说明/README.md)。未依赖未经确认的外部公共数据集。
