# EventHDR-FPGA 学习笔记 03：Python 算法原理与复现

> 项目：EventHDR-FPGA（EFHI-03 DVS 事件相机 FPGA 预处理 IP）  
> 前置阅读：`01_EventHDR-FPGA_项目背景与理论基础.md`、`02_项目目录结构与代码框架.md`  
> 本章目标：能够在不使用 FPGA 的情况下，独立理解、运行、验证双路预处理算法，并为下一步 RTL 仿真建立数值基准。

**本章重点是动手复现，而不是重新学习第一章的成像理论或第二章的目录结构。** 先运行项目原始 Python 参考模型，再用独立的小规模模型理解每个计算步骤，最后逐项比对。

版本说明：本文依据前两篇笔记中对 v2 需求和原工程的整理。当前未取得原始 ZIP 或本地 `model/` 源码，因此项目函数名、输入输出契约来自已有笔记，函数签名、原始回归命令及实际输出文件名需在本机核实。本文提供的 `demo_*`、`round_even_ratio` 等是独立教学代码，不冒充原工程函数；其中默认数学规则来自前文，溢出、非法输入及 APS 整数化等细节需进一步对照原源码。文末区分教学测试与原工程复现的状态。

## 目录

- [0. 本阶段的学习路线](#0-本阶段的学习路线)
- [1. Python 参考模型的输入与输出](#1-python-参考模型的输入与输出)
- [2. 本地环境与原工程基线](#2-本地环境与原工程基线)
- [3. Event2D 二进制读取](#3-event2d-二进制读取)
- [4. 时间窗切分与 ROI](#4-时间窗切分与-roi)
- [5. Q12 时间权重与 Voxel 累加](#5-q12-时间权重与-voxel-累加)
- [6. Absmax 与 INT8 量化](#6-absmax-与-int8-量化)
- [7. APS 图像预处理](#7-aps-图像预处理)
- [8. HWC 与 CHW 及二进制输出](#8-hwc-与-chw-及二进制输出)
- [9. 完整 Python 教学实验](#9-完整-python-教学实验)
- [10. 可视化中间数据](#10-可视化中间数据)
- [11. 原工程复现与 Golden Data 比对](#11-原工程复现与-golden-data-比对)
- [12. 从 Python 到 RTL](#12-从-python-到-rtl)
- [13. 本章验收与下一步](#13-本章验收与下一步)

---

## 0. 本阶段的学习路线

前两篇已经解决“为什么做”和“代码在哪里”。这一次要解决“给一组输入，能不能自己算出正确的输出”。不要直接进入 Vivado，也不需要先训练神经网络或连接 AXU15EG。

```mermaid
flowchart TD
    A[核对并运行原始 Python 基线] --> B[构造少量 Event2D]
    B --> C[手算窗口 ROI Q12 与 Voxel]
    C --> D[运行独立教学模型]
    D --> E[比较中间量与 INT8]
    E --> F[复现 APS 图像通路]
    F --> G[验证 HWC 与二进制格式]
    G --> H[使用相同输入比较原工程 Golden]
    H --> I[进入 RTL 单模块仿真]
```

| 实验 | 主要学习对象 | 完成标志 |
|---|---|---|
| 1 | Event2D 读取 | 能解释每条记录的 16 字节 |
| 2 | 窗口与 ROI | 知道哪些事件被保留、哪些被丢弃 |
| 3 | Q12 与体素 | 能手算并检查两个相邻 bin 的贡献 |
| 4 | Absmax 量化 | 能得到全局 M 与正确的有符号 INT8 |
| 5 | APS | 能验证 3×3 平均、裁剪、BGR/RGB |
| 6 | 完整输出 | 能生成两个最终张量及 Q12 中间结果 |
| 7 | 原工程比对 | 同一输入和配置下逐元素定位差异 |

---

## 1. Python 参考模型的输入与输出

### 1.1 整体数据流

```mermaid
flowchart LR
    A[Event2D N 条记录] --> B[时间窗与 ROI]
    B --> C[Q12 权重]
    C --> D[Q12 Voxel int32]
    D --> E[全局 Absmax]
    E --> F[Event INT8]
    G[APS BGR888 4K] --> H[3×3 面积平均]
    H --> I[ROI 与颜色重排]
    I --> J[LDR UINT8]
    F --> K[下游 NPU 输入]
    J --> K
```

这张图描述完整预处理的逻辑行为，不等于原始 Python 模型已经实现所有步骤。前两篇指出，`ldr_prepare()` 仅包含裁剪和颜色重排，4K 缩放需结合 RTL 与其测试验证；本章另外提供教学用 3×3 缩放实现。

### 1.2 默认参数与字节数

| 对象 | 形状或参数 | dtype | 紧密排布大小 |
|---|---|---|---:|
| DVS 事件 | N 条，坐标范围 1280×720 | 结构化记录 | 16N B |
| APS 输入 | 2160×3840×3（HWC） | uint8 | 24,883,200 B |
| APS 720P 中间图（逻辑上） | 720×1280×3 | uint8 | 2,764,800 B |
| Q12 Voxel / scratch | 600×800×5 | int32 | 9,600,000 B |
| Event INT8 | 600×800×5 | int8 | 2,400,000 B |
| LDR UINT8 | 600×800×3 | uint8 | 1,440,000 B |

- 时间窗 T：5000 或 10000 µs；本章默认取 10000 µs。
- 默认 ROI：左上角 `(240,60)`，宽 800、高 600。
- 时间节点数 B：5；Q12 缩放因子 Q：4096。
- DDR 张量为 HWC；Python 内部可能使用 CHW。
- 最终两个 NPU 输入总计 3,840,000 B，不包含中间 scratch、元数据或额外对齐空间。

### 1.3 对照原始 Python 文件

| 文件 | 阅读重点 |
|---|---|
| `model/event2d_io.py` | 16 B 记录定义、读写、端序 |
| `model/window_slicer.py` | 时间窗、索引、排序要求 |
| `model/preprocess_ref.py` | `events_to_voxel_q12()`、`quantize_int8()`、`ldr_prepare()`、`chw_to_hwc()` |
| `model/regression.py` | 原始软件回归入口及断言 |
| `model/gen_golden*.py` | Golden 生成脚本（文件名模式，非真实单一文件） |
| `test_data/` | 输入、配置和参考输出 |

具体函数参数不要先猜，先看声明、调用者及测试。上述文件索引沿用第二篇，须核对当前工程版本。

---

## 2. 本地环境与原工程基线

### 2.1 在 Windows PowerShell 中准备

在 VS Code 中打开你的项目目录。若真正的源码在子目录，先进入含 `model/`、`rtl/`、`sim/` 的工程根目录。

```powershell
Set-Location -LiteralPath 'D:\我\大学\program\EventHDR-FPGA'
Get-ChildItem -Force
Get-ChildItem -LiteralPath model -Recurse -File
Get-ChildItem -LiteralPath test_data -Recurse -File |
    Select-Object FullName, Length
python --version
python -m pip --version
```

若工程由 Git 管理，先记录当前提交和修改情况：

```powershell
git rev-parse --show-toplevel
git rev-parse HEAD
git status --short
```

不要清除已有修改。为教学实验建议使用独立环境及独立输出目录（不覆盖 `test_data/`）。如果已经有可运行的原项目 Python 环境，先保留它用于原版回归。

```powershell
python -m venv .venv-eventhdr
$py = (Resolve-Path '.venv-eventhdr\Scripts\python.exe').Path
& $py -m pip install numpy matplotlib
& $py -c "import numpy; print(numpy.__version__)"
```

不必安装 PyTorch、CUDA 或 Vivado 才能运行本章教学代码。原工程如果有额外依赖，以它的 `requirements.txt`、`pyproject.toml` 或 README 为准，不要把这里的教学依赖当作原项目完整依赖。

### 2.2 先读实际入口再运行

```powershell
Get-ChildItem -LiteralPath model -Recurse -File -Filter '*.py' |
    Select-String -Pattern '^\s*def\s+|^\s*(from|import)\s+|__main__|argparse|add_argument'
Get-Content -LiteralPath 'model/preprocess_ref.py'
Get-Content -LiteralPath 'model/window_slicer.py'
Get-Content -LiteralPath 'model/regression.py'
Get-ChildItem -LiteralPath model -Recurse -File -Filter 'gen_golden*.py'
```

先检查原脚本是否会覆盖测试数据，是否要求从仓库根目录运行，是否使用包内相对导入，是否有命令行参数。确认有安全的帮助入口后可尝试 `python model/regression.py --help`；若使用包导入，则可能需要 `python -m model.regression --help`。这两条是候选检查方式，不是已验证的原工程命令；也不要在没有阅读入口的情况下盲目运行 `--help`（有些脚本会忽略它并直接执行）。

原工程基线应记录：提交号、Python 版本、输入文件及哈希、窗口/ROI/FLAGS、原始运行命令、返回码、输出文件和测试结果。先保存已有 Golden，再生成新结果到独立目录；不要为了让测试通过而修改原版模型。

---

## 3. Event2D 二进制读取

### 3.1 一条记录的格式

| 字节偏移 | 字段 | 类型 |
|---|---|---|
| 0–1 | x | little-endian uint16 |
| 2–3 | y | little-endian uint16 |
| 4 | p | uint8，低位有效 |
| 5–7 | pad | 3 B 保留 |
| 8–15 | t | little-endian uint64，µs |

例如事件 `(x=240, y=60, p=1, t=93125)`，若保留字节全零，十六进制为：

```text
f0 00 3c 00 01 00 00 00 c5 6b 01 00 00 00 00 00
```

注意 p 的低位是编码，不是直接参加计算的有符号极性：`p & 1` 为 0 时贡献为 -1，为 1 时贡献为 +1。

### 3.2 用 NumPy 定义结构化数据

普通二维数组要求所有列统一 dtype，而 Event2D 的字段类型不同。结构化 dtype 可以精确对应内存格式。

```python
import numpy as np

EVENT_DTYPE = np.dtype([
    ('x', '<u2'), ('y', '<u2'), ('p', 'u1'),
    ('pad', 'V3'), ('t', '<u8'),
])
assert EVENT_DTYPE.itemsize == 16
```

`np.fromfile(path, dtype=EVENT_DTYPE)` 可读取裸二进制文件。先检查文件长度是 16 的倍数，且时间戳单调非降；允许相同时间戳，不能擅自去重。带文件头的格式则必须按真实格式解析。

这不是 EVT3 解码。当前项目的输入是已经解码的 Event2D，不能直接把相机厂商的原始 EVT3 文件交给上述读取器。

---

## 4. 时间窗切分与 ROI

### 4.1 时间窗

默认使用窗终点模式：

$$t_0=t_{end}-T,\qquad t_0\le t<t_{end}$$

假设 `t_end=100000`、`T=10000`，则有效区间为 `[90000,100000)`。

| t（µs） | 是否在窗内 |
|---:|---|
| 89999 | 否 |
| 90000 | 是 |
| 93125 | 是 |
| 99999 | 是 |
| 100000 | 否 |

Python 对有序时间戳可用两次 `np.searchsorted(..., side='left')` 找到起止下标，再切片；等价于线性筛选，但避免遍历不相关窗口。硬件 `EVT_SEEK` 属于可选优化，不能因为 Python 用了二分查找就认为 RTL 默认也启用了它。

若开启 `WIN_CENTER`，应按实际 FLAGS 和软件接口计算中心窗口，本章代码仅覆盖默认窗终点模式。

### 4.2 ROI 筛选与坐标重映射

默认范围：`240 <= x < 1040`、`60 <= y < 660`。

$$x'=x-240,\qquad y'=y-60$$

| 原始坐标 (x,y) | ROI 内坐标 | 是否保留 |
|---|---|---|
| (239,60) | — | 否 |
| (240,60) | (0,0) | 是 |
| (640,360) | (400,300) | 是 |
| (1039,659) | (799,599) | 是 |
| (1040,659) | — | 否 |

特别注意 NumPy 数组索引是 `[y,x,c]`，而事件常用 `(x,y)` 表述；不要反过来。无符号 x/y 应先转换为 Python 整数或适当的有符号类型再做减法，否则 ROI 外坐标可能下溢。

---

## 5. Q12 时间权重与 Voxel 累加

### 5.1 从时间戳得到两个权重

B=5，时间节点编号为 0、1、2、3、4。

$$u=\frac{(t-t_0)(B-1)}{T}$$

$$u_Q=\operatorname{round}_{even}\left(\frac{(t-t_0)(B-1)\times4096}{T}\right)$$

```python
left = u_q >> 12
right = left + 1
w_right = u_q & 0xFFF
w_left = 4096 - w_right
```

只对有效 bin 且非零权重进行写入。靠近窗口右端时如果舍入得到最后一个节点，右侧无效节点的权重为零；不能对数组 bin 5 写入。Q12 中 4096 表示 1.0，而不是最大只能表示 4095。

### 5.2 半数取偶的精确整数实现

对于非负整数 n 和正整数 d，先算商 q 与余数 r：

- `2*r < d`：取 q。
- `2*r > d`：取 q+1。
- `2*r == d`：取偶数，即 q 为奇数时加一。

负数先对绝对值进行相同舍入，再恢复符号。例如 2.5→2，3.5→4，-2.5→-2，-3.5→-4。Python `//` 对负数向负无穷取整，不能简单用它代替 RTL 舍入。

### 5.3 一组贯穿全章的手算事件

采用默认窗口，构造以下五条有序事件。所有 pad 为零。

| 序号 | x | y | p | t | 行为 |
|---:|---:|---:|---:|---:|---|
| 0 | 240 | 60 | 1 | 89999 | 窗外 |
| 1 | 241 | 60 | 1 | 90000 | ROI (1,0)，bin 0 加 4096 |
| 2 | 240 | 60 | 1 | 93125 | ROI (0,0)，bin 1 加 3072，bin 2 加 1024 |
| 3 | 240 | 60 | 0 | 95000 | ROI (0,0)，bin 2 减 4096 |
| 4 | 240 | 60 | 1 | 100000 | 窗外 |

第 2 条有效计算（序号 2）中，`u=1.25`，`u_q=5120=0x1400`，左节点为 1，右节点为 2，权重 3072 与 1024。第 3 条为负极性，`u=2`，权重全部在 bin 2。

最终 Q12 Voxel 非零元素只有三个：

| HWC 坐标 (y,x,bin) | Q12 int32 值 |
|---|---:|
| (0,0,1) | 3072 |
| (0,0,2) | -3072 |
| (0,1,0) | 4096 |

```text
pixel (x=0,y=0): [0, 3072, -3072, 0, 0]
pixel (x=1,y=0): [4096, 0, 0, 0, 0]
```

总和为 4096：两条正极性和一条负极性，每条净贡献的绝对值均为 4096。这是无溢出、全部合法权重均被写入时的一项便捷检查，但仅检查总和不够，必须比较具体位置。

### 5.4 累加与溢出

对每个 bin，执行 `old + polarity * weight`。不要直接覆盖 old，也不能将负极性当作零。重复坐标是合法情况；NumPy 高级索引的 `a[idx] += value` 在重复索引时可能无法正确累加，可采用循环或 `np.add.at`（仍需独立处理溢出策略）。

教学实现逐项使用 Python int 算出新值，并在超出 int32 时抛错，避免 NumPy 静默环绕。原工程究竟采用逐次饱和、报错、溢出标志或其他策略，需要核对 `events_to_voxel_q12()` 与 `accum_engine.sv`；教学代码不声明在溢出场景下与其一致。

---

## 6. Absmax 与 INT8 量化

### 6.1 全局最大绝对值

$$M=\max_{y,x,b}|V[y,x,b]|$$

这是整个 600×800×5 张量的一个标量，不是每个像素一个 M，也不是每个 bin 一个 M。

$$q=\operatorname{clip}_{[-128,127]}\left(\operatorname{round}_{even}\left(\frac{127V}{M}\right)\right)$$

M=0 时输出全零。计算 `abs` 前应先把 int32 扩为 int64，否则 `abs(-2147483648)` 在 int32 中无法正确表示。

### 6.2 延续上一节算例

全局 M=4096。

| Q12 值 | 127×V/M | 量化值 |
|---:|---:|---:|
| 3072 | 95.25 | 95 |
| -3072 | -95.25 | -95 |
| 4096 | 127 | 127 |
| 0 | 0 | 0 |

因此两像素的结果为：

```text
pixel (0,0): [0, 95, -95, 0, 0]
pixel (1,0): [127, 0, 0, 0, 0]
```

另一个专门测试 ties-to-even 的例子：`V=[-8192,-4096,0,4096,8192]`，M=8192，结果为 `[-127,-64,0,64,127]`。

事件量化后的数值近似归一化值 `q/127`。它不是原始 Q12 值除以 4096，也不能通过直接转换 `astype(np.int8)` 得到。历史兼容舍入 FLAGS 不在本章默认模型覆盖范围内。

---

## 7. APS 图像预处理

### 7.1 原始代码与完整硬件要求的区别

| 操作 | 本项目当前需求（前两篇整理） | 本章做法 |
|---|---|---|
| 4K → 720P | 3×3 面积平均 | 独立教学函数实现 |
| 720P → 800×600 | ROI 裁剪 | 用数组切片实现 |
| BGR → RGB | 按配置通道重排 | 默认反转最后一维 |
| Gamma | 现行算法不做 | 不添加 |

`ldr_prepare()` 据前两篇笔记不包含完整 4K 缩放；不能把直接传 4K 图像给这个函数等同于完成整个 APS 硬件通路。读取其输入形状约定，并查 `rtl/ldr_path.sv` 与 `sim/tb_ldr_resize.sv`。

### 7.2 3×3 面积平均

每个 720P 像素对应输入 4K 图像的一个 3×3 区域，对 B、G、R 三个通道独立求平均。

```text
一个颜色通道的 3×3 像素块：
10  20  30
40  50  60   --> (10+...+90)/9 = 50
70  80  90
```

9 个 8 bit 像素相加的最大值为 2295，不能用 uint8 保存总和。教学代码用 uint32 累加，使用 `(sum+4)//9` 实现最接近整数的平均。分母为 9，整数总和不会产生精确的 .5；但若实际 RTL 使用截断或近似倒数，其结果可能不同，必须通过源代码或仿真确认。

### 7.3 ROI 与 RGB

先做 3840×2160 → 1280×720，再取 `[60:660,240:1040,:]`。若先裁后缩，应裁原图 `[180:1980,720:3120,:]`；对无重叠 3×3 平均且相同边界和取整，这两个做法等价。

如果某个缩放后的像素为 BGR `[10,20,30]`，转为 RGB 后是 `[30,20,10]`。形状始终为 HWC `(600,800,3)`，dtype 为 uint8，不要把 0～255 先除以 255 再保存为 uint8（会丢失几乎全部信息）。

本章假设 APS 裸数据无行填充，真实输入存在 stride 时应按行读取并去除填充，不能直接 reshape。

---

## 8. HWC 与 CHW 及二进制输出

### 8.1 相同元素，不同存储顺序

```python
chw = hwc.transpose(2, 0, 1)
hwc_again = chw.transpose(1, 2, 0)
assert np.array_equal(hwc, hwc_again)
```

这不是 `reshape` 能替代的操作。输出裸二进制前应明确 HWC 排列并转换为 C-contiguous。

| 布局 | 元素偏移 |
|---|---|
| HWC | `(y*W+x)*C+c` |
| CHW | `(c*H+y)*W+x` |

Q12 scratch 元素占 4 字节，HWC 地址偏移为 `((y*800+x)*5+c)*4`。如 `(x=0,y=0,c=2)` 为第 8 字节，保存 -3072，其 int32 小端字节为 `00 f4 ff ff`。INT8 同一元素偏移为 2 字节，值 -95 的原始字节为 `a1`（无符号查看为 161）。

### 8.2 文件格式的区别

- `.npy` 有 NumPy 文件头，保存形状和 dtype，适合 Python 分析。
- 裸 `.bin` 不保存形状和 dtype，适合 DDR/RTL Testbench 对比，但必须另有配置约定。
- PNG 适合观察图像，不是数值 Golden，尤其不能代替有符号事件体素或 int32 scratch。

输出时 Q12 明确使用 `<i4`，Event 使用 `i1`，LDR 使用 `u1`。以下教学实验同时保存 `.npy` 和裸二进制。

---

## 9. 完整 Python 教学实验

### 9.1 保存并运行

下面是一份可独立运行的代码，将前面所有步骤组合起来。不依赖原工程函数名和调用参数，不改动 `model/`。建议保存为 `study03/demo_preprocess.py`，教学数据输出到该文件同级的 `outputs/`。

```powershell
New-Item -ItemType Directory -Force -Path 'study03' | Out-Null
# 在 VS Code 中创建 study03/demo_preprocess.py，将下一段完整 Python 代码保存进去。
& $py 'study03/demo_preprocess.py'
```

若使用已有环境且没有定义 `$py`，用 `python study03/demo_preprocess.py` 即可。

### 9.2 完整代码

```python
from pathlib import Path
import numpy as np

EVENT_DTYPE = np.dtype([
    ('x', '<u2'), ('y', '<u2'), ('p', 'u1'),
    ('pad', 'V3'), ('t', '<u8'),
])
Q = 4096
BINS = 5
ROI = (240, 60, 800, 600)  # x0, y0, width, height
T_END, T = 100000, 10000


def demo_read_event2d(path):
    path = Path(path)
    if path.stat().st_size % EVENT_DTYPE.itemsize:
        raise ValueError('Event2D file length is not a multiple of 16')
    events = np.fromfile(path, dtype=EVENT_DTYPE)
    if np.any(events['t'][1:] < events['t'][:-1]):
        raise ValueError('Timestamps must be nondecreasing')
    return events


def round_even_ratio(n, d):
    """Exact integer round-to-nearest, ties-to-even; d > 0."""
    n, d = int(n), int(d)
    if d <= 0:
        raise ValueError('Denominator must be positive')
    q, r = divmod(abs(n), d)
    q += int(2*r > d or (2*r == d and q % 2 == 1))
    return -q if n < 0 else q


def demo_window(events, t_end, duration):
    if duration not in (5000, 10000) or not duration <= t_end <= 2**64-1:
        raise ValueError('Invalid default-mode time window')
    t0 = t_end - duration
    ts = events['t']
    if np.any(ts[1:] < ts[:-1]):
        raise ValueError('Timestamps must be nondecreasing')
    lo = int(np.searchsorted(ts, np.uint64(t0), side='left'))
    hi = int(np.searchsorted(ts, np.uint64(t_end), side='left'))
    return events[lo:hi], t0


def demo_weights(dt, duration):
    if not 0 <= dt < duration:
        raise ValueError('Event outside time window')
    u_q = round_even_ratio(dt * (BINS-1) * Q, duration)
    left, wr = u_q >> 12, u_q & (Q-1)
    return ((left, Q-wr), (left+1, wr))


def demo_voxel(events, t_end=T_END, duration=T, roi=ROI):
    x0, y0, width, height = roi
    if not (0 <= x0 < x0+width <= 1280 and
            0 <= y0 < y0+height <= 720):
        raise ValueError('ROI outside sensor')
    selected, t0 = demo_window(events, t_end, duration)
    v = np.zeros((height, width, BINS), dtype=np.int32)
    used = 0
    limits = np.iinfo(np.int32)
    for e in selected:
        x, y = int(e['x'])-x0, int(e['y'])-y0
        if not (0 <= x < width and 0 <= y < height):
            continue
        p = 1 if int(e['p']) & 1 else -1
        dt = int(e['t'])-t0
        used += 1
        for c, w in demo_weights(dt, duration):
            if not (0 <= c < BINS) or w == 0:
                continue
            new = int(v[y, x, c]) + p*w
            if not limits.min <= new <= limits.max:
                raise OverflowError('Teaching model: int32 overflow')
            v[y, x, c] = new
    return v, len(selected), used


def demo_quantize(v):
    a = v.astype(np.int64)  # safe for abs(INT32_MIN) and *127
    m = int(np.max(np.abs(a))) if a.size else 0
    if m == 0:
        return np.zeros(v.shape, dtype=np.int8), m
    n = np.abs(a) * 127
    q, r = np.divmod(n, m)
    q += ((2*r > m) | ((2*r == m) & (q % 2 == 1)))
    q = np.where(a < 0, -q, q)
    return np.clip(q, -128, 127).astype(np.int8), m


def demo_resize3(image):
    if image.ndim != 3 or image.shape[2] != 3 or image.dtype != np.uint8:
        raise ValueError('Expected HWC uint8 image')
    h, w, c = image.shape
    if h % 3 or w % 3:
        raise ValueError('Image dimensions must be divisible by 3')
    sums = image.reshape(h//3, 3, w//3, 3, c).sum(
        axis=(1, 3), dtype=np.uint32)
    return ((sums + 4)//9).astype(np.uint8)


def demo_ldr(aps_4k, roi=ROI):
    if aps_4k.shape != (2160, 3840, 3):
        raise ValueError('Expected 4K BGR888 input')
    x0, y0, w, h = roi
    if not (0 <= x0 < x0+w <= 1280 and 0 <= y0 < y0+h <= 720):
        raise ValueError('ROI outside resized image')
    small = demo_resize3(aps_4k)
    return np.ascontiguousarray(small[y0:y0+h, x0:x0+w, ::-1])


def make_events(rows):
    events = np.zeros(len(rows), dtype=EVENT_DTYPE)
    for i, (x, y, p, t) in enumerate(rows):
        events[i]['x'] = x
        events[i]['y'] = y
        events[i]['p'] = p
        events[i]['t'] = t
    return events


def main():
    out = Path(__file__).resolve().parent / 'outputs'
    out.mkdir(exist_ok=True)
    assert EVENT_DTYPE.itemsize == 16
    assert [EVENT_DTYPE.fields[k][1] for k in ('x','y','p','pad','t')] == [0,2,4,5,8]
    for n, d, expect in [(5,2,2), (7,2,4), (-5,2,-2), (-7,2,-4)]:
        assert round_even_ratio(n,d) == expect

    events = make_events([
        (240,60,1,89999), (241,60,1,90000),
        (240,60,1,93125), (240,60,0,95000),
        (240,60,1,100000),
    ])
    events.tofile(out/'demo_events.bin')
    assert events[2].tobytes().hex(' ') == 'f0 00 3c 00 01 00 00 00 c5 6b 01 00 00 00 00 00'
    events = demo_read_event2d(out/'demo_events.bin')
    v, selected, used = demo_voxel(events)
    q, m = demo_quantize(v)
    assert (selected, used, m) == (3,3,4096)
    assert v[0,0].tolist() == [0,3072,-3072,0,0]
    assert v[0,1].tolist() == [4096,0,0,0,0]
    assert q[0,0].tolist() == [0,95,-95,0,0]
    assert q[0,1].tolist() == [127,0,0,0,0]
    assert np.count_nonzero(v) == 3 and int(v.sum(dtype=np.int64)) == 4096

    # ROI edges and repeated timestamp: 2 inside, 2 outside.
    edges = make_events([(239,60,1,90000), (240,60,1,90000),
                         (1039,659,1,90000), (1040,659,1,90000)])
    ev, n, valid = demo_voxel(edges)
    assert (n,valid) == (4,2) and ev[0,0,0] == ev[599,799,0] == 4096
    # Same address, opposite polarities cancel exactly.
    cancel = make_events([(240,60,1,93125), (240,60,0,93125)])
    cv, _, _ = demo_voxel(cancel)
    cq, cm = demo_quantize(cv)
    assert cm == 0 and not np.any(cq)
    empty, _, _ = demo_voxel(make_events([]))
    assert not np.any(empty)
    assert demo_weights(3125,10000) == ((1,3072),(2,1024))
    for duration in (5000,10000):
        assert demo_weights(0,duration) == ((0,4096),(1,0))
        for dt in (0,1,duration-1):
            weights = demo_weights(dt,duration)
            assert sum(w for _,w in weights) == Q
            assert all(0 <= c < BINS or w == 0 for c,w in weights)
    half, hm = demo_quantize(np.array([-8192,-4096,0,4096,8192],dtype=np.int32))
    assert hm == 8192 and half.tolist() == [-127,-64,0,64,127]
    extreme, em = demo_quantize(np.array([-2**31,2**31-1],dtype=np.int32))
    assert em == 2**31 and extreme.tolist() == [-127,127]

    # 3x3 local average and a noninteger nearest-rounding case.
    block = np.repeat(np.arange(10,100,10,dtype=np.uint8).reshape(3,3,1),3,axis=2)
    assert demo_resize3(block)[0,0].tolist() == [50,50,50]
    block2 = np.zeros((3,3,3),dtype=np.uint8)
    block2[0,0] = [5,4,255]
    assert demo_resize3(block2)[0,0].tolist() == [1,0,28]

    # Synthetic full-size APS, not a real camera frame.
    aps = np.empty((2160,3840,3), dtype=np.uint8)
    aps[:] = [10,20,30]  # BGR
    aps[180:183,720:723] = [40,50,60]  # first ROI pixel
    ldr = demo_ldr(aps)
    assert ldr.shape == (600,800,3) and ldr.dtype == np.uint8
    assert ldr[0,0].tolist() == [60,50,40]
    assert ldr[0,1].tolist() == [30,20,10]

    assert np.array_equal(v, v.transpose(2,0,1).transpose(1,2,0))
    assert (v.shape, v.dtype) == ((600,800,5), np.dtype('int32'))
    assert q.shape == (600,800,5) and q.dtype == np.int8
    aps.tofile(out/'demo_aps_bgr.bin')
    for name, a, dtype, size in [
        ('demo_q12_hwc',v,'<i4',9600000),
        ('demo_event_int8_hwc',q,'i1',2400000),
        ('demo_ldr_uint8_hwc',ldr,'u1',1440000),
    ]:
        a = np.ascontiguousarray(a,dtype=dtype)
        np.save(out/(name+'.npy'),a)
        path = out/(name+'.bin')
        a.tofile(path)
        assert path.stat().st_size == size
        assert np.array_equal(np.fromfile(path,dtype=dtype).reshape(a.shape),a)
        print(name, a.shape, a.dtype, size, 'bytes')
    assert (out/'demo_events.bin').stat().st_size == 80
    assert (out/'demo_aps_bgr.bin').stat().st_size == 24883200
    print(f'events={len(events)}, window={selected}, roi={used}, M={m}')
    print('DEMO PASS')


if __name__ == '__main__':
    main()
```

### 9.3 预期结果

```text
demo_q12_hwc (600, 800, 5) int32 9600000 bytes
demo_event_int8_hwc (600, 800, 5) int8 2400000 bytes
demo_ldr_uint8_hwc (600, 800, 3) uint8 1440000 bytes
events=5, window=3, roi=3, M=4096
DEMO PASS
```

输出目录：

```text
study03/
|-- demo_preprocess.py
`-- outputs/
    |-- demo_events.bin
    |-- demo_aps_bgr.bin
    |-- demo_q12_hwc.npy
    |-- demo_q12_hwc.bin
    |-- demo_event_int8_hwc.npy
    |-- demo_event_int8_hwc.bin
    |-- demo_ldr_uint8_hwc.npy
    `-- demo_ldr_uint8_hwc.bin
```

这些是独立教学实验文件，不是原项目已经认证的 Golden。再次运行会覆盖这些 `demo_` 文件，不会修改项目的 `model/` 或 `test_data/`。测试通过表示教学实现满足本章明确列出的断言，不能证明对原始 RTL 逐位一致，也不是 15 FPS 性能验证。

### 9.4 建议亲手修改的四个实验

1. 将序号 2 的极性由 1 改为 0，手算后修改对应断言；注意 M 也会变化。
2. 将时间窗改为 5000 µs，并重新计算哪些事件进入窗口。注意同一个绝对时间戳的归一化位置会变化。
3. 构造两条相同像素、时间和极性的事件，检查累加是否翻倍；再改为相反极性观察抵消。
4. 将 APS 的第一个 ROI 对应块改为非均匀值，分别手算 B/G/R 平均和 RGB 输出。

---

## 10. 可视化中间数据

运行教学实验后，在 `study03/` 中创建 `plot_demo.py`，保存以下代码。它将五个时间通道分别显示，负值与正值用统一色标，APS 直接用 RGB 显示。样本事件只有三个非零元素，故只绘制左上角 5×5 区域，否则在全图中几乎看不到。

```python
from pathlib import Path
import numpy as np
import matplotlib.pyplot as plt

root = Path(__file__).resolve().parent / 'outputs'
v = np.load(root/'demo_q12_hwc.npy')
q = np.load(root/'demo_event_int8_hwc.npy')
ldr = np.load(root/'demo_ldr_uint8_hwc.npy')

fig, axes = plt.subplots(2,5,figsize=(12,5),layout='constrained')
m = max(1,int(np.abs(v.astype(np.int64)).max()))
for c in range(5):
    a = axes[0,c].imshow(v[:5,:5,c],cmap='RdBu_r',vmin=-m,vmax=m)
    b = axes[1,c].imshow(q[:5,:5,c],cmap='RdBu_r',vmin=-127,vmax=127)
    axes[0,c].set_title(f'Q12 bin {c}')
    axes[1,c].set_title(f'INT8 bin {c}')
fig.colorbar(a,ax=axes[0,:].tolist(),shrink=.8)
fig.colorbar(b,ax=axes[1,:].tolist(),shrink=.8)
fig.savefig(root/'demo_voxel.png',dpi=160)

fig2, ax = plt.subplots()
ax.imshow(ldr)
ax.set_title('LDR RGB - synthetic input')
ax.axis('off')
fig2.savefig(root/'demo_ldr.png',dpi=160)
plt.show()
```

```powershell
& $py 'study03/plot_demo.py'
```

阅读图像时应区分：事件通道的颜色只是用于表示正负累加值的伪彩色；LDR 的颜色才代表 RGB 像素。对于真实事件输入，可以将五个 bin 分开观察，并统计有效事件数、非零体素数、min/max、M、量化范围。可视化不能替代逐元素检查。

---

## 11. 原工程复现与 Golden Data 比对

### 11.1 真正的复现分为两个层次

| 层次 | 输入 | 比较对象 | 能证明什么 |
|---|---|---|---|
| 教学验证 | 人工构造的少量事件、合成 APS | 手算结果与断言 | 理解并验证默认数学规则 |
| 原工程复现 | 原项目真实或官方测试数据 | 原始回归、Golden 与独立模型 | 在指定配置和数据集下复现参考结果 |

不能以第一层成功替代第二层。本章代码不是原始 `preprocess_ref.py` 的替代品。

### 11.2 按顺序定位并运行

1. 在 `model/` 中查找 `events_to_voxel_q12()`、`quantize_int8()` 等函数的真实签名，以及 `regression.py` 的调用方式。
2. 阅读 `test_data/` 的 README、配置和文件类型，确认哪些是输入，哪些是 Golden，以及是否使用 HWC/CHW、裸 bin、npy、stride 或额外文件头。
3. 在不覆盖原测试数据的情况下，运行原版回归并记录输出。若脚本只能写固定位置，先复制工程或备份数据，在独立副本中运行。
4. 使用同一份输入、同一窗口和 ROI、同一量化/APS 配置调用原始参考函数；输出到独立目录。
5. 通过小型适配脚本调用本章教学函数，按原版布局转换后比较。若有不一致，保留原版并定位差异，不先修改其算法。

真实输入的窗口可能是中心模式、APS 可能为已缩放的 720P、量化可能采用兼容舍入；先匹配配置，否则比较无意义。对没有源数据的输出不能反推宣称完整复现。

### 11.3 逐元素比较工具

以下函数适用于已确认形状、dtype、端序一致的两个裸二进制张量。它会报告首个差异位置、差异数量及最大绝对误差。

```python
from pathlib import Path
import numpy as np


def compare_bin(reference, actual, shape, dtype):
    dtype = np.dtype(dtype)
    expected_bytes = int(np.prod(shape)) * dtype.itemsize
    for path in (reference, actual):
        if Path(path).stat().st_size != expected_bytes:
            raise ValueError(f'Unexpected size: {path}')
    ref = np.fromfile(reference, dtype=dtype).reshape(shape)
    got = np.fromfile(actual, dtype=dtype).reshape(shape)
    delta = got.astype(np.int64) - ref.astype(np.int64)
    count = int(np.count_nonzero(delta))
    maxerr = int(np.max(np.abs(delta))) if delta.size else 0
    print('mismatch=', count, 'max_abs_error=', maxerr)
    if count:
        loc = tuple(int(i) for i in np.unravel_index(
            int(np.argmax(delta != 0)), shape))
        print('first mismatch:', loc, 'ref=', int(ref[loc]), 'got=', int(got[loc]))
    return count == 0
```

例如 Q12 的 shape 是 `(600,800,5)`、dtype 为 `<i4`；Event INT8 为 `(600,800,5)`、`i1`；LDR UINT8 为 `(600,800,3)`、`u1`。调用时替换为实际文件路径，不要假设官方文件名与本章的 `demo_` 一样。原始结果如果是 `.npy`，用 `np.load` 读取，不应直接使用裸 bin 比较器。

### 11.4 差异定位顺序

| 第一个出现差异的对象 | 优先检查 |
|---|---|
| Event2D 条数或字段 | 记录字节数、端序、文件头、时间单位 |
| 窗内事件数 | t0、t_end、中心/终点模式、端点规则 |
| ROI 有效事件数 | x/y 顺序、ROI 起点、边界 |
| Q12 权重 | B-1、4096、ties-to-even、定点倒数系数 |
| Q12 Voxel | 极性、重复索引、溢出、初值、HWC/CHW |
| 全局 M | 是否全张量、INT32_MIN、是否扫描完整 |
| Event INT8 | 量化公式、舍入模式、符号及打包 |
| APS/LDR | 输入分辨率、stride、平均取整、ROI、BGR/RGB |

在同一数值契约下，整数参考结果原则上应逐元素一致。若原项目明确定义某些近似算法允许误差，应按真实测试规范记录容差，不能自行设定误差阈值来掩盖错误。

### 11.5 应保存的复现报告

```text
工程版本 / commit:
Python 及依赖版本:
原始运行命令与返回码:
输入文件、字节数、SHA-256:
时间窗模式 / t_end / T / ROI / FLAGS:
APS 输入形状、stride、通道顺序:
窗内事件数 / ROI 有效事件数:
Q12 shape / dtype / mismatch:
Absmax M（reference / actual）:
Event INT8 mismatch / max_abs_error:
LDR UINT8 mismatch / max_abs_error:
PASS / FAIL / BLOCKED 及原因:
```

若原始程序没有直接暴露某个中间量，将其记为“未导出”而非假填 0。可以在独立副本中增加只读调试输出，保留原版基线和差异记录。

---

## 12. 从 Python 到 RTL

### 12.1 软件与硬件的对应关系

| Python 学习对象 | RTL 文件（沿用第二篇索引） | 下一阶段观察点 |
|---|---|---|
| Event2D 解析与筛选 | `evt_reader.sv` | 字段拆分、时间/坐标边界、valid/ready |
| Q12 权重计算 | `q12_weight.sv` | 定点乘法、移位、取整、左右 bin |
| Voxel 初始化 | `scratch_clear.sv` | 清零范围与完成条件 |
| Voxel 累加 | `accum_engine.sv` | HWC 地址、RMW、同址冲突、溢出 |
| 全局 M | `absmax_quant.sv` | scratch 扫描、最大负值、全局范围 |
| 单元素量化 | `quant_core.sv` | 有符号舍入、零分支、输出位宽 |
| APS 处理 | `ldr_path.sv` | 3×3 平均、行缓冲、裁剪、通道重排 |
| Golden 比对 | `sim/tb_arith_core.sv`、`sim/tb_ldr_resize.sv` 等 | 断言、测试数据、逐位比较 |

这些是算法职责映射，不等于真实模块实例层次或每拍信号关系。下一篇再检查端口、时钟、状态机、AXI 和 Testbench。

### 12.2 为什么 Python 正确还不够

Python 直接访问数组，而 RTL 需要计算地址、发出 DDR 请求、等待数据、处理反压及写响应。即使单个算术模块正确，多个累加器访问同一位置时也可能出现冲突，或全局 M 在最后一次写回之前扫描而产生错误。因此必须分别验证算术、存储事务、顶层调度。

本章不测 FPGA 延迟、资源、功耗或 15 FPS，不将 Python 执行时间与 FPGA 硬件吞吐直接等同。

---

## 13. 本章验收与下一步

### 13.1 学习验收清单

- [ ] 已核对 `model/` 的真实源码和原始回归入口。
- [ ] 能自己解释 Event2D 每个字段及 16 B 格式。
- [ ] 能手算窗口边界、ROI 和两个 Q12 权重。
- [ ] 能解释重复像素累加、负极性及 int32 溢出问题。
- [ ] 能手算 M 和 INT8，理解半数取偶和 M=0。
- [ ] 能手算 3×3 APS 平均与 BGR/RGB 重排。
- [ ] 已运行教学实验并生成三个数值输出文件及两个最终 NPU 张量（后者包含在前三者中）。
- [ ] 已使用项目原始数据运行原版参考模型，保留命令、配置和结果。
- [ ] 已核对原工程 Golden 或记录每个未完成的比对项及原因。

### 13.2 建议的下一篇

`04_RTL模块原理与功能仿真.md`（建议名称）。顺序：先 `q12_weight.sv` 和 `quant_core.sv` 对照本章算例，然后测试事件读取、累加、清零和 APS；最后才进行 IP 顶层功能仿真。不要一开始就生成 bitstream。

### 13.3 本章依据及验证边界

- `01_EventHDR-FPGA_项目背景与理论基础.md`：第 2.4 节 Event2D 格式，第 3.4 节张量，第 4.1～4.6 节窗口、ROI、Q12、量化及 APS，第 16 节资料索引。
- `02_项目目录结构与代码框架.md`：第 3～4 节 Python 与 Golden，第 6～7 节事件/APS RTL，第 15～16 节阅读顺序与复现建议。
- 后续原工程核对优先使用 `docs/需求基线与预算_v2.md`、`docs/窗口切分与定位方案.md`、`docs/PS-PL接口规格.md`、`model/preprocess_ref.py`、`rtl/q12_weight.sv`、`rtl/quant_core.sv`、`rtl/ldr_path.sv` 与相应 Testbench。

本文的独立教学脚本已在 Python + NumPy 环境中执行，得到 `DEMO PASS`（包括默认算例、ROI 边界、空窗口、抵消、取整、量化极值、合成 4K APS、布局和二进制回读）。原始工程源码、真实输入、原始回归及 Golden 尚未取得或执行；精确硬件舍入、溢出策略和 FLAGS 行为仍需本机核对。教学验证不等于原工程已复现。
