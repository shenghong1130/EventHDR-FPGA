# EFHI-2 预处理流程说明

## 概述

本文件夹包含 EFHI-2 事件相机 HDR 重建系统中**预处理流水线**的完整说明文件，涵盖从相机原始数据到 NPU int8 输入张量的全链路。

## 文件清单

| 文件 | 说明 |
|---|---|
| `events2voxel.py` | 事件→五通道体素的 Python 参考实现（golden model），定义了 soft-binning 算法 |
| `rehdr06_test_psnr_int8.cpp` | NPU 侧部署测试代码，包含 LDR gamma 校正（新版算法预处理取消了gamma校正）、event 归一化量化、NPU 推理与 PSNR/SSIM 评估 |
| `EFHI2预处理系统IP实现与验证说明.docx` | FPGA 系统级 IP 文档（14 章），涵盖 EVT3 解码、中心裁剪、Q12 体素化、DDR 累加、AXI DMA、PS 驱动、综合验证（WNS=0.909ns 通过） |
| `梁硕周报与后续方案_20260927.docx` | 周报，包含当前进度、已有模块验证状态、后续 9 个待开发模块 |

## 预处理流程

```
事件相机 (1280x720)                  RGB相机 (3840x2160 -> 1280x720)
     |                                         |
  EVT3 word流                                RGB像素流
     |                                         |
  EVT3解码器                               中心裁剪 (1280x720 -> 800x600)
     |                                         |
  中心裁剪 (1280x720 -> 800x600)            gamma 2.2 校正
     |                                         |
  Q12 soft-binning 体素化 (5通道)           uint8 [3, 600, 800]
     |                                         |
  DDR累加器 (int32 Q12)                        |
     |                                         |
  abs_max归一化 + int8量化                  |
     |                                         |
  int8 [5, 600, 800]                           |
     \                                        /
      \                                      /
       -----------> NPU 推理 <--------------
                       |
                    HDR输出
```

## 各文件对应的预处理环节

| 环节 | 对应文件 |
|---|---|
| 事件→体素算法 (soft-binning, 权重分配) | events2voxel.py |
| FPGA EVT3解码 + 裁剪 + 体素化 + DDR累加 | EFHI2预处理系统IP实现与验证说明.docx |
| abs_max归一化 + int8量化 (FPGA + NPU侧) | EFHI2预处理系统IP实现与验证说明.docx + rehdr06_test_psnr_int8.cpp |
| LDR gamma校正 (NPU侧参考) | rehdr06_test_psnr_int8.cpp |
| NPU输入格式约定 (scale, zero_point) | rehdr06_test_psnr_int8.cpp |
| 综合验证与时序收敛 | EFHI2预处理系统IP实现与验证说明.docx |
| 当前进度与后续计划 | 梁硕周报与后续方案_20260927.docx |

## 关键参数

| 参数 | 值 |
|---|---|
| 事件相机 | Dvsense IMX646, 1280x720, EVT3格式 |
| 输出分辨率 | 800x600 (中心裁剪) |
| 体素通道数 | 5 |
| 时间窗口 | 5ms 或 10ms (可配置) |
| Q12定点精度 | 4096 = 1.0 (一个完整事件) |
| Event输入dtype | signed int8, scale=0.007874, zero_point=0 |
| LDR输入dtype | uint8, scale=0.003922, zero_point=0 |
| 目标器件 | Zynq-7020 (xc7z020clg400-1) |
| 综合时序 | WNS = 0.909ns (通过) |

## 建议阅读顺序

1. **events2voxel.py** — 先理解体素化算法原理
2. **EFHI2预处理系统IP实现与验证说明.docx** — 再看 FPGA 硬件实现
3. **rehdr06_test_psnr_int8.cpp** — 最后看 NPU 侧如何接收和使用预处理结果
4. **周报** — 了解整体进度和后续计划
