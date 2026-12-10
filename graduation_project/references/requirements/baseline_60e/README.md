# EFHI-03 FPGA 预处理 IP 设计工程

面向 EFHI-03 的 FPGA 预处理 IP：把"DMA 搬入 DDR 的两路相机数据"加工成"NPU 可直接消费的两路张量"，
目标是在 **30 fps 帧预算（33.3 ms）** 内完成一帧两路处理。

- 事件通路：DVS **Event2D 16 字节记录**（720p）→ 时间窗过滤 → 中心裁剪 800×600 → 五节点 Q12 软分配 →
  int32 累加 → 全局 absmax → int8 量化 → `event int8 HWC 600×800×5`
- LDR 通路：APS **8bit 3×1280×720**（30 fps）→ 中心裁剪 → 颜色顺序重排（**无 gamma**）→ `LDR uint8 HWC 600×800×3`

## 阅读顺序

1. `docs/架构设计规格书.md` —— 主交付：系统上下文、数据流、模块划分、时钟/复位域、性能目标、未定项
2. `docs/接口与寄存器定义.md` —— 寄存器表、**AXI 主口分工（方案 A）**、内存映射、所有权与缓存一致性、状态/错误码
3. `docs/窗口切分与定位方案.md` —— 写时对齐切窗（`EVT_ADDR/REC_COUNT`），边界不丢不重论证
4. `docs/高吞吐微架构.md` —— 多累加引擎分片、冲突转发、倒数乘法、合并写、ping-pong
5. `docs/带宽与时序预算.md` —— USB 3.0 传输瓶颈推导 + 事件率口径（相机峰值 320 Mevent/s）+ 固定 T=10 ms 的预算核算（ZU15EG）
6. `model/` —— Python 行为参考与 golden 生成；`analysis/` —— 可执行带宽预算；`rtl/` —— 模块骨架与仿真骨架

## 关键设计决策（已定）

| 决策 | 内容 | 理由 |
| --- | --- | --- |
| 输入格式 | **Event2D 16B 直连**，移除 EVT3 解码器 | 上板数据已是解码后记录，每记录恰好一事件，无 VECT/epoch/协议错误处理 |
| 窗口获取 | **写时对齐**：PS 收数时切窗，直接给 `EVT_ADDR/REC_COUNT` | PS 是生产者，天然知道边界；IP 无需索引/二分/搜索 |
| 内存访问 | **方案 A**：输入、scratch、输出全部走 IP 自带的 AXI4 主口；DMA 仅 PS↔USB 侧 | scratch 随机读改写需 IP 精细控制；省一层 DMA 握手 |
| 数值口径 | Q12（4096=1.0）、两权重和恒 4096、int32 饱和、`round(127×V/M)`、无 gamma、不做 resize | 与 EFHI-03 训练/golden 口径一致 |
| 时间戳有序性 | 严格单调（已确认）→ `SKEW_US` 默认 0 | 定位可精确到记录级 |

## 已定决策（原未定项回填）

| # | 项 | 结论 | 对设计的影响 |
| --- | --- | --- | --- |
| 1 | DVS 事件率 / 时间窗 | 相机峰值 **100 Mevent/s**；**T 默认 10 ms（可配 5 ms）**（→ 100 万事件/窗） | 参考模型/预算默认 T=10000；`K_Q` 按 T 选择（107374 / 214748） |
| 2 | APS 30 fps / 4K→720p 缩放 | **PS 侧完成** | IP 不做 resize |
| 3 | APS–DVS 空间配准 | **PS 侧完成** | IP 不做几何重采样（送入的已是 DVS 坐标系 RGB） |
| 4 | 窗口相位（`t0` 锚点） | **由 PS 定义/处理** | IP 只执行 `t0 ≤ t < t0+T` 过滤 |
| 5 | USB 3.0 双流并发 | USB 3.0 **可承载**：100 Mevent/s × 1.75 B = 175 MB/s < 余量 317 MB/s | 无需相机端限流 |
| 6 | 目标器件 / DDR | **Zynq UltraScale+ ZU15EG**；DDR 有效带宽按通用评估 **4–8 GB/s** | 并行度按实测带宽确定 |

> 未定数值均标注 **[通用评估假设]**，可用 `analysis/bandwidth_budget.py` 的
> `--usb-mbps / --evt3-bytes / --aps-mbps / --ddr` 参数替换。

## 快速开始（参考模型）

```bash
# 生成行为参考与 golden
python model/gen_golden.py --out ../out_golden
# 窗口切分原型自检
python model/window_slicer.py --selftest
# 带宽/时序预算表
python analysis/bandwidth_budget.py --meps 100,200,320 --T-us 10000 --ddr 4.0,6.0,8.0
```

> 注：本工程为**新 IP 设计**，不改动任何既有已验证 RTL；仅在寄存器/接口风格上保持向后可移植。
