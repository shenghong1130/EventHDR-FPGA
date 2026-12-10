# EventHDR-FPGA Explorer

面向 `graduation_project/` 真实源码的本地交互式 FPGA 工程学习平台。所有新增源码、配置、工具、预览和文档均在 `web/`；不新建 Git 仓库、不提交推送、不运行原工程修补脚本、不覆盖原始 Golden。

## 启动

需要 Node.js 20.19+ 或 22.12+、npm，以及 Python 3.10+。当前环境使用 Node 24、Python 3.13。日常网站运行只需要前端服务，不需要 Vivado、ModelSim、FPGA 或数据库。

```powershell
cd "D:\我\大学\program\EventHDR-FPGA\web"
npm install
npm run dev
```

访问 **http://127.0.0.1:5175/**。默认只监听回环地址，`strictPort=true`；端口冲突会退出，不自动改端口。开发服务支持源码热更新。

```powershell
npm run build          # TypeScript 检查与生产构建，输出 dist/
npm run preview        # 同样使用回环地址与固定 5175；先停止 dev 释放端口
npm test               # Vitest 数值测试，包含原 Python 参考向量
npm run test:e2e       # Playwright 浏览器验收；先启动 dev，默认使用已安装的 Microsoft Edge
npm run refresh-data   # 重新扫描、生成快照和有上限的数据预览
npm run check-data     # 原工程 SHA256、源码路径与模块引用检查
```

`refresh-data` 仅使用 Python 标准库，不执行原始项目脚本。首次可能花几十秒读取约 289MB 原工程与生成多组预览。日常启动无需重新生成。

## 页面与功能

| 页面 | 可操作内容 |
|---|---|
| 项目总览 `/` | DVS / APS → FPGA → 双张量 → 下游 NPU；节点详情、双击展开 |
| 数据流 `/flow` | DVS/APS 切换，播放/暂停/单步/速度，分阶段高亮，形状/位宽/大小与带宽计算 |
| PS/PL `/system` | 单/双 DDR、控制/DVS/APS/Scratch/AXI/CDC 筛选，任务时序、寄存器偏移和实际解码 |
| IP 架构 `/ip` | 功能分组、条件实例、宏配置、三级展开、分页子实例、参数/端口绑定、真实顶层 FSM |
| RTL Explorer `/rtl` | 所有 RTL module 与 svh、按文件/功能/时钟/层次/算法查看，端口图和真实位宽 |
| 算法实验室 `/algorithms` | Event2D、时间窗、ROI、Q12、Voxel、RMW、Absmax、INT8、APS Resize、HWC/CHW 十项实验 |
| 实际数据 `/data` | 10 组交付数据的事件采样、APS 缩略图、五通道热图、原坐标查询、清单/哈希检查、本地文件读取 |
| AXI/DDR `/memory` | 五通道、VALID/READY、4KB burst 拆分、Outstanding 动画、MM2S/CDC、A/B 缓冲 |
| 验证 `/verification` | 所有 34 个 TB 的 DUT/检查代码/入口，历史报告边界，浏览器本地逐字节文件比较 |
| 性能 `/performance` | 周期/时钟/FPS/总线/突发/队列计算，访存账本，当前报告缺口与历史版本 |
| 项目目录 `/project` | 可展开目录、文件/类型搜索、01/02/03 笔记、函数/RTL/算法/TB 关联索引 |

全局 Ctrl+K 搜索 module、函数、寄存器、算法、AXI 信号和文档。源码查看器只读，支持 SystemVerilog/Python/Tcl 高亮、搜索、行号、声明/状态机定位、复制附近片段。Markdown 支持 GFM 表格、代码、KaTeX 和 Mermaid；Word 需求提供正文/表格文字提取，不保留版式或图片。

框图可拖动平移、按钮缩放、Ctrl+滚轮缩放、Fit View、MiniMap 和全屏；普通滚轮滚动页面。窗口或面板尺寸变化后自动重新适应。较长实例树分页显示，不让整棵树缩成不可读小字。浅/深主题保存在浏览器本地。

## 技术与目录

React 19、TypeScript、Vite、React Router、XYFlow、Lucide、Prism、react-markdown、KaTeX、Mermaid、Vitest、Playwright。样式使用本地 CSS；没有为了依赖列表额外引入 Tailwind、状态库或数据库。字体使用系统字体回退，无外部字体服务依赖。

```text
web/
|-- src/
|   |-- components/           # 框图、统一详情、源码/文档
|   |-- pages/                # 十一个路由的页面与交互
|   |-- data/catalog.ts       # 人工核对的统一语义与关联
|   |-- utils/algorithms.ts   # 可测试的整数教学计算
|   |-- context.tsx           # 工程索引与跨页面选择
|   |-- types.ts
|   |-- App.tsx
|   `-- styles.css
|-- public/generated/        # 结构化索引、按需快照、有限预览
|-- tools/                   # 只读提取、预览、校验、报告与参考向量
|-- tests/                   # Vitest 与原 Python 独立参考向量
|-- docs/                    # 分析、验收与原始哈希基线
|-- vite.config.ts
`-- README.md
```

## 来源与可信范围

自动索引覆盖原始工程 467 个文件及当前根目录学习笔记；RTL 为 19 个 `.sv` 文件中 21 个 module，另有两份 `.svh`。module ID 为实际 module 名，函数 ID 为 `path::function`。关键关系和参数有原始路径/行号，网页源码快照按文件懒加载。

Python 函数用 AST 提取实际签名和调用表达式。SV 用注释保位、平衡括号、指定宏配置的词法读取，加人工核对顶层路由；保留 generate/参数条件，**没有运行 Vivado elaboration**。`connections.json` 是简单同名信号绑定索引，不能视为完整网表。综合状态、上游/下游、算法和测试语义由统一 catalog 维护，不从文件名自动猜测。

真实数据统计来自当前二进制；Manifest 内容单独保留。Event2D 最多抽样 3000 条，APS 缩略图 160×90，张量按每通道 8×8 区块选绝对值最大元素生成 100×75 预览，并保留原坐标。原始大型二进制没有复制到网站，不会在首页全量加载。

手动文件选择只在浏览器本地解析，不上传。Event2D 仅读前缀 3000 条，统计范围有标注；固定尺寸 Q12/INT8 可显式载入并精确查询元素。文件比较每文件上限 32MiB。

算法、握手、队列与播放动画均为教学模型，不是逐周期 RTL 波形。历史性能、资源或 PASS 保留日期/来源；本次网页/Python 测试不能代替 FPGA 验收。

详细证据与版本核对见 [源码分析与网站数据映射](docs/源码分析与网站数据映射.md)，本次验证见 [测试与验收记录](docs/测试与验收记录.md)。

## 刷新与扩展

1. 更新原工程后运行 `npm run refresh-data`。它仅向 `web/public/generated/` 与网站文档目录写入，不写原始源文件。浏览器刷新后加载新索引。
2. 添加 RTL 后，声明/参数/端口/实例会被扫描；在 `src/data/catalog.ts` 为 module ID 补充人工核实的说明、算法、Python 和文档。先检查参数/generate 分支，再添加逻辑关系图；不要将词法绑定当 elaboration。
3. 添加算法实验：在 catalog 的 algorithms 加 ID、源码关联，在 `AlgorithmLab.tsx` 加交互组件，把纯计算放到 `utils/algorithms.ts`，以手算或独立参考模型加入 Vitest。
4. 参考模型改变后，可执行 `python -B tools/generate_reference_vectors.py` 重新生成 Python fixture（此步骤需要 NumPy）。应检查参考模型改动原因与 fixture diff，不能只更新预期值掩盖回归。
5. 新学习笔记放工程根目录，名称以两位数字开头，例如 `04_RTL模块设计与功能仿真.md`；refresh 后自动进入文档与搜索。没有的章节不预建占位文件。
6. `python -B tools/build_analysis_report.py` 重新生成源码分析报告；报告根据当前预览输出清单差异。网站维护文档也可在项目目录中阅读。

## 已执行的网站检查

Vitest 35/35、Playwright 23/23、原始 Python regression 9/9 通过；生产构建与原工程 467 个文件哈希核查通过。Playwright 在独立无界面 Edge 中执行，不切换用户已有标签页；其他机器没有 Edge 时，可在 `playwright.config.ts` 选择已安装的 Chromium 通道，并按 Playwright 官方方式安装对应浏览器。

## 已发现的工程限制

- `sw/`、`ip_repo/` 为空，`gen_golden_real.py` 为零字节；已打包 IP、PS 应用与部分 wrapper/构建产物未交付。
- Tcl 与 TB 存在旧的 `rtl/rtl`、`rtl/tb`、`fpga/vivado_proj_t22` 等路径依赖；未证明一键重建最新 bit/XSA 可行。
- 六组真实数据 Manifest 存在文件长度、哈希或缺失资产不一致；部分事件文件是全帧，Manifest 仍描述切窗。frame_w1 的体素/INT8 哈希也不符。网站保留差异，不修改原数据。
- `ldr_prepare()` 不做完整 resize；另一个生成入口有 `resize3x3_area()`。当前 RTL 请求三条完整源行并补齐，600 输出行实际请求 20,889,600B，不能使用 ROI 有效像素 12.96MB 代替。
- Python 最后一次性 clip 与 RTL 逐次饱和的溢出后反向贡献可能不等价；引擎冲突转发表仍为 TODO。
- 部分宏/模块头注释落后于运算体；CLEAR_CTRL bit1/2 仅见注释，当前写解码只实现 bit0。
- 完整 BD 仿真数据注入与真板 ACCEPTED=0 问题见 2026-11-02 交接；本次未重跑 RTL/硬件，也没有把历史 WNS/资源当本次结果。
- 当前无 Git 元数据。原始 `graduation_project/` 通过哈希核查；工作期间根目录笔记由外部更名/新增，单独记录，不由网站工具覆盖。

所有依赖锁定在 package-lock.json。安装时 npm 报告低严重性依赖审计项，未执行可能引入破坏性变更的 `npm audit fix --force`。
