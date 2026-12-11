# 03 Python 实验与任务验收

本目录为独立学习实验，原工程保持原状。完整教程在根目录 [03](../../03_Python算法原理与复现.md)，工程索引在 [02](../../02_项目目录结构与代码框架.md)，理论补充在 [01](../../01_EventHDR-FPGA_项目背景与理论基础.md)。

在仓库根目录 PowerShell 复现：

~~~powershell
$env:PYTHONDONTWRITEBYTECODE = '1'
$env:PYTHONIOENCODING = 'utf-8'
python -B experiments/03_python/scripts/reproduce.py
python -B experiments/03_python/scripts/check_additional.py
python -B experiments/03_python/scripts/plot_results.py
~~~

已在Python3.13.12、NumPy2.5.2、Matplotlib3.11.2实际执行；原BMP分支还依赖cv2，本次使用raw APS。无需相机或Vivado。

可选文档/保护复查：

~~~powershell
python -B experiments/03_python/scripts/validate_delivery.py
node experiments/03_python/scripts/check_render.mjs
~~~

后者仅读取现有web/node_modules中的Mermaid/KaTeX/Playwright并使用本机Edge，不修改web。保护快照来自任务开始时，旧网站截图缺失另见末尾。

| 汇报项 | 本次结果及证据 |
|---|---|
| 1. 修改哪些Markdown | 根目录01、02、03；未创建04～07，实验README只作运行/验收索引。 |
| 2. 01补充什么 | 保留主体理论，补应用/本地数据来源、PS/PL/NPU边界、v1/v2及本次验证范围；修正原模型饱和语义、APS原缩放函数位置。 |
| 3. 02如何重组 | ASCII分组目录、逐文件数据字节/格式/来源/读取工具、7个model文件、RTL功能表、实例/算法/总线三图、34个TB、全部Tcl/文档索引及构建缺项。 |
| 4. 03如何结合原源码 | 核心函数统一9项讲解，直接摘原代码；实际CLI、8条事件手算、全量比较和6幅图；旧教学实现保留为辅助并交叉比较。 |
| 5. DVS/APS在哪里 | graduation_project/test_data；首次选out_golden/events_event2d.bin与aps_frame_0000.bin，4K用gold_4k；完整清单在outputs/data_inventory.json。 |
| 6. 真实还是人工 | out_golden事件为合成，512条为确定性激励。frame/frame1文档声称相机采集，事件hash与源记录相符，但采集/配对原证据缺失；APS是随包镜像，720p有交付包画布构造线索，4K生成配置不全。真实性不能独立确认。 |
| 7. 公共数据/外部依赖 | 未确认公共数据集及URL，不虚构。旧demo、format_info、原APS/raw、NPU数据/模型缺失；当前CPU实验不依赖这些外部资产。 |
| 8. 文件大小 | 合成Event2D3200000B；512条8192B；frame10396224B、frame1 10514464B；APS720p2764800B、4K24883200B；Q12 9600000B、Event2400000B、LDR1440000B。 |
| 9. 原运行命令 | reproduce.py通过subprocess调用原regression、window_slicer --selftest、gen_golden、gen_golden_from_events；全部argv/cwd/耗时在results.json和03§10。 |
| 10. 结果/耗时 | 原回归9/9，1.706s；切窗1.261s；生成器自检3.024s；首轮4K生成4.904s。均为壁钟时间，不当作硬件周期或历史性能。 |
| 11. Golden | 合成Q12/INT8、五幅720p LDR、4K LDR一致。六窗全帧配置五窗一致、frame_w1与旧清单不一致；按case2前缀Q12/INT8一致，case3正确中心/热点配置适配后三路一致。首轮FAIL保留；六窗缺APS配对验证未执行。 |
| 12. 图和文件 | 6幅PNG：DVS/极性/ROI、时间窗、五bin Q12/INT8、量化直方图、APS取整、APS流水线；新bin/manifest、比较JSON、输入副本和baseline_04；logs保留原stdout/stderr。 |
| 13. 模型未覆盖 | 原Python不内置center/HOT_EN，适配器补输入/参数；AXI/DataMover/MIG/CDC/控制/irq等非数学模型范围。最后clip与RTL逐次饱和在溢出后抵消时不同。 |
| 14. 未解决 | 旧六窗metadata、12项APS/LDR缺失、center文字式奇数跨度舍入、外部采集/NPU/板级资产；本次仅诊断，未改原文件。另有20张旧web截图消失，原因未确认。 |
| 15. 原工程保护 | 全467文件hash一致，无新增/缺失；原Python/RTL/Tcl/TB/输入/Golden均未改，未Git提交推送。web现存文件内容不变，截图缺失单列。 |
| 16. 进入04 | 可以从已验证合成及明确配置的case1/2/3开始；先补所选TB依赖、统一宏/WIN_IDX/LDR_FRAME。尚非完整板级或相机到NPU验收。 |

证据：[原入口/全量比较](outputs/results.json)、[案例配置](outputs/additional_results.json)、[04基线](outputs/baseline_04.json)、[数据清单](outputs/data_inventory.json)、[原文件清单](outputs/source_inventory.json)、[保护/链接检查](logs/validation.json)、[公式/图渲染](logs/render_validation.json)。

三份UTF-8无BOM，七阶段及当前行加粗、末尾四节、相对文件/锚点均检查；9张Mermaid实际解析渲染通过，46处公式KaTeX通过；6幅实验图已查看。

保护检查整体passed不是全绿：原467文件保护和笔记检查通过，但初始快照内web/docs/screenshots下20张旧截图在最终检查时缺失，现存489个网站文件内容未变。本次没有向web发出写入或删除命令，也未重建/恢复截图，因此validation.json保留missing_since_snapshot和整体false。不能将此解释为算法复现失败，也不能谎称整个工作区完全未变。
