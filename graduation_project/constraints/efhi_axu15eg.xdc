# ============================================================================
#  efhi_axu15eg.xdc —— 本设计**没有板级 IO**，全部走 PS（MIO + PS DDR）
#    · 时钟：由 PS pl_clk0 经 block design 自动传播（无需 create_clock）
#    · 复位：PS pl_resetn0 → proc_sys_reset
#    · 数据：PS DDR4，经 S_AXI_HP0_FPD
#  ⇒ 这里只放与布局无关的全局属性；将来若要加心跳 LED，在此加 PACKAGE_PIN/IOSTANDARD
# ============================================================================
set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]
set_property BITSTREAM.CONFIG.UNUSEDPIN PULLNONE  [current_design]

# ============================================================================
#  CDC 时钟组（★2026-10-29 首次跑通 impl 时暴露，16559 个 endpoint 时序失败）
#
#  现象：phys_opt 后 WNS = -5.766 ns / TNS = -16543 ns，WHS = -1.801 ns（9431 个 hold）
#  最差路径：
#     Source:      .../u_core/u_ui_mig/u_rdata/mem_reg[11][20]/C   (mmcm_clkout0, 300 MHz)
#     Destination: .../u_core/u_absmax_quant/m_reg_reg[10]/CE      (clk_pl_0,      100 MHz)
#     Requirement: 3.333 ns        ← Vivado 按**源时钟**（300 MHz）约束
#     Data Path:   7.171 ns        ← 27 级逻辑（CARRY8×10），在 100 MHz 下完全够用
#     ⇒ 失败的根因不是逻辑太慢，是**缺少 CDC 声明**
#
#  结构：clk_pl_0(100 MHz) 与 MIG 的 ui_clk(mmcm_clkout0, 300 MHz) 之间，
#        只通过 ui_async_bridge 的 4 条 gray 码双时钟 FIFO 连接
#        （rtl/rtl/ui_async_bridge.sv:11 注释、:45-83 实现；
#          顶层 efhi_preprocess_top.sv:1473-1481 例化）。
#        双端口 RAM 的 mem_reg 由写时钟驱动，读端口在另一域
#        ⇒ Vivado 把它当成"300 MHz → 100 MHz 的同步路径"来算，必然违例。
#
#  sys_clk_clk_p 是 PL DDR4 的 200 MHz 参考时钟，
#  它经 MMCM 派生 mmcm_clkout0/5/6 ⇒ 与参考同组，不与 clk_pl_0 同组。
# ============================================================================
set_clock_groups -asynchronous \
    -group [get_clocks -include_generated_clocks clk_pl_0] \
    -group [get_clocks -include_generated_clocks sys_clk_clk_p]

# 注：dbg_hub 的 BSCAN TCK 由 Vivado 自动约束为异步，无需在此声明。
