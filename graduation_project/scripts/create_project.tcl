# ============================================================================
#  create_project.tcl —— 生成 ALINX AXU15EG（XCZU15EG-2FFVB1156I）的完整 Vivado 工程
#
#  用法（工程根目录）：
#     1) vivado -mode batch -source fpga/package_ip.tcl      ;# 先打 IP（产物 fpga/ip_repo）
#     2) vivado -mode batch -source fpga/create_project.tcl  ;# 建工程 + BD + 综合
#
#  环境变量：
#     EFHI_SYNTH=0   只建工程与 BD，不跑综合（默认 1 = 跑综合）
#     EFHI_IMPL=1    综合后再跑到 route_design（默认 0）
#     EFHI_JOBS=n    并行 jobs（默认 8）
#
#  Block design（system.bd）拓扑 —— 单时钟域、无板级 IO：
#
#     PS pl_clk0 (~100 MHz) ──┬──────────────────────────────┐
#                             │                              │
#   [ZynqMP PS]               │  ┌────────────┐   ┌────────┐ │   ┌──────────────────┐
#   M_AXI_HPM0_LPD ──► axi_smc_ctrl ──►  efhi_0 S_AXI (AXI4-Lite, 4 KB @0xA000_0000)
#   S_AXI_HP0_FPD  ◄── axi_dwidth(S:256b→M:128b) ◄── efhi_0 M_AXI (AXI4, 256b, ID 6b)
#   pl_ps_irq0     ◄── efhi_0 irq
#
#  要点：
#    · PS DDR4（4 GB）由 PS 侧 MIG 管理；IP 作为 AXI 主口经 HP0 读写同一片 DDR
#      ⇒ PS 与 IP 共享同一地址空间，PS 侧必须是**物理连续 + 非缓存/一致性维护**的内存
#    · ZynqMP S_AXI_HP0 数据位宽固定 128 bit ⇒ 256→128 位宽转换（IP 主口 256b）
#    · IP 主口 ID 恒 0 ⇒ ID 位宽直接做 6 bit 与 HP0 对齐，无需 ID 重映射
#    · pl_clk0 目标 100 MHz（本 IP 在该点的综合结果 WNS +0.825 ns / 0 失败端点）
# ============================================================================
set script_dir [file normalize [file dirname [info script]]]
set root       [file normalize [file join $script_dir ..]]
set part_name  xczu15eg-ffvb1156-2-i
set proj_name  efhi_axu15eg
set proj_dir   [file join $script_dir vivado_proj]
set ip_repo    [file join $script_dir ip_repo]
set ip_dir     [file join $ip_repo efhi_preprocess_1.0]
set do_synth   1
set do_impl    0
set jobs       8
if {[info exists ::env(EFHI_SYNTH)] && $::env(EFHI_SYNTH) eq "0"} { set do_synth 0 }
if {[info exists ::env(EFHI_IMPL)]  && $::env(EFHI_IMPL)  eq "1"} { set do_impl  1 }
if {[info exists ::env(EFHI_JOBS)]} { set jobs $::env(EFHI_JOBS) }

puts "=== EFHI project: part=$part_name synth=$do_synth impl=$do_impl jobs=$jobs ==="
if {![file exists [file join $ip_dir component.xml]]} {
    error "找不到打包好的 IP：$ip_dir —— 请先跑 vivado -mode batch -source fpga/package_ip.tcl"
}

# ---------------------------------------------------------------- 工程
create_project -force $proj_name $proj_dir -part $part_name
set_property target_language Verilog [current_project]
set_property ip_repo_paths [list $ip_repo] [current_project]
update_ip_catalog -rebuild

# 注：RTL 已不含任何"综合专用"宏（2026-10-19）——
#   · q12_weight 的 dt→Q12 归一化：K_Q 倒数乘法（对合法 T=5000/10000 可证明逐位一致）
#   · quant_core 的 127V/M 量化：K = floor(2^38/M) 倒数乘法 + **余数校正**（对任意 M、V 逐位一致）
#   两者都是仿真/综合同一份代码，不再需要 SYNTH_KQ_ONLY，也不需要 EFHI_KQ 开关。
puts "=== IP in catalog: [get_ipdefs -filter {NAME == user.org:user:efhi_preprocess}] ==="

# ---------------------------------------------------------------- Block design
create_bd_design system

# ---- PS ---------------------------------------------------------------------
set ps [create_bd_cell -type ip -vlnv xilinx.com:ip:zynq_ultra_ps_e:3.4 zynq_ultra_ps_e_0]
source [file join $script_dir board alinx_axu15eg ps_config.tcl]
set_ps_config zynq_ultra_ps_e_0
# 控制口用 **HPM0_FPD**（GP0）：APU 是 FPD 主设备，标准做法。
#   ⚠ 上板实测教训（2026-10-19）：控制口挂在 M_AXI_HPM0_LPD（GP2）时，
#     A53 访问 0x8000_0000 得到的是 **地址译码错误（DAP 0x3C000021）而不是超时**
#     ⇒ APU 侧到 LPD 主口没有通路；HPM0_LPD 只适合 LPD 内部主设备（如 ADMA）。
set_property -dict [list \
    CONFIG.PSU__USE__M_AXI_GP0          {1} \
    CONFIG.PSU__USE__M_AXI_GP2          {0} \
    CONFIG.PSU__USE__S_AXI_GP2          {1} \
    CONFIG.PSU__USE__IRQ0               {1} \
    CONFIG.PSU__FPGA_PL0_ENABLE         {1} \
    CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ {100} \
] $ps
puts "=== DDRC MEM_TYPE = [get_property CONFIG.PSU__DDRC__MEM_TYPE $ps] \
       BUS_WIDTH = [get_property CONFIG.PSU__DDRC__BUS_WIDTH $ps] \
       CAP = [get_property CONFIG.PSU__DDRC__DEVICE_CAPACITY $ps] \
       pl_clk0 = [get_property CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ $ps] MHz ==="

# ---- 控制通路：SmartConnect（1 主 1 从，AXI4-Lite）---------------------------
set smc_lite [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 axi_smc_ctrl]
set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {1}] $smc_lite

# ---- 数据通路：256b → 128b 位宽转换 -----------------------------------------
# 上板实测（2026-10-19）：用 axi_dwidth_converter 做 256→128 时，IP 主口读挂在
# HP0 上永远不返回（ERROR_CODE=9 看门狗超时、ACCEPTED=0），同一板子同一条 HP0
# 用"128b 直连"的另一个设计却正常。这里改用 SmartConnect 做位宽转换（它会自动
# 完成 256→128 的 downsizing，Xilinx 推荐做法），以区分"转换器"还是"主口"问题。
set smc_data [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 axi_smc_data]
set_property -dict [list \
    CONFIG.NUM_SI {1} \
    CONFIG.NUM_MI {1} \
    CONFIG.NUM_CLKS {1} \
] $smc_data
set_property -dict [list CONFIG.SI_DATA_WIDTH {256} CONFIG.MI_DATA_WIDTH {128}] $smc_data

# ---- 复位：PS pl_resetn0 → 同步复位 ----------------------------------------
set rst [create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 rst_ps]
# ⚠ 上板实测教训（2026-10-19）：proc_sys_reset 的 ext_reset_in 默认**高有效**，
#   而 PS 的 pl_resetn0 是**低有效**；直接相连 ⇒ peripheral_aresetn 恒 0 ⇒
#   整个 PL 永久复位 ⇒ AXI 从口永不应答 ⇒ CPU 读寄存器挂死总线。
#   （Xilinx 的 apply_bd_automation 会自动设 C_EXT_RESET_HIGH=0，手写脚本必须显式设）
set_property -dict [list CONFIG.C_EXT_RESET_HIGH {0}] $rst

# ---- 被测 IP ---------------------------------------------------------------
set efhi [create_bd_cell -type ip -vlnv user.org:user:efhi_preprocess:1.0 efhi_0]
set_property -dict [list \
    CONFIG.NUM_ENGINES         {4} \
    CONFIG.C_S_AXI_ADDR_WIDTH  {12} \
    CONFIG.M_AXI_ADDR_WIDTH    {64} \
    CONFIG.M_AXI_DATA_WIDTH    {256} \
    CONFIG.M_AXI_ID_WIDTH      {6} \
] $efhi

# ---- 接口连线 --------------------------------------------------------------
connect_bd_intf_net [get_bd_intf_pins zynq_ultra_ps_e_0/M_AXI_HPM0_FPD] [get_bd_intf_pins axi_smc_ctrl/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins axi_smc_ctrl/M00_AXI]             [get_bd_intf_pins efhi_0/S_AXI]
connect_bd_intf_net [get_bd_intf_pins efhi_0/M_AXI]                      [get_bd_intf_pins axi_smc_data/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins axi_smc_data/M00_AXI]              [get_bd_intf_pins zynq_ultra_ps_e_0/S_AXI_HP0_FPD]

# ---- 时钟 / 复位 -----------------------------------------------------------
connect_bd_net [get_bd_pins zynq_ultra_ps_e_0/pl_clk0] \
    [get_bd_pins zynq_ultra_ps_e_0/maxihpm0_fpd_aclk] \
    [get_bd_pins zynq_ultra_ps_e_0/saxihp0_fpd_aclk] \
    [get_bd_pins axi_smc_ctrl/aclk] \
    [get_bd_pins efhi_0/clk] \
    [get_bd_pins axi_smc_data/aclk] \
    [get_bd_pins rst_ps/slowest_sync_clk]
connect_bd_net [get_bd_pins zynq_ultra_ps_e_0/pl_resetn0] [get_bd_pins rst_ps/ext_reset_in]
connect_bd_net [get_bd_pins rst_ps/peripheral_aresetn] \
    [get_bd_pins axi_smc_ctrl/aresetn] \
    [get_bd_pins efhi_0/reset_n] \
    [get_bd_pins axi_smc_data/aresetn]

# ---- 中断 ------------------------------------------------------------------
connect_bd_net [get_bd_pins efhi_0/irq] [get_bd_pins zynq_ultra_ps_e_0/pl_ps_irq0]

# ---- 地址映射 --------------------------------------------------------------
# 地址分配：全部交给自动分配（HPM0_FPD 的可用 aperture 与 LPD 不同，
# 强指定 0x8000_0000 会被拒绝）。实际落点见下方打印，软件侧基址要与之一致。
assign_bd_address
puts "=== address segments ==="
foreach seg [get_bd_addr_segs -of_objects [get_bd_addr_spaces]] {
    puts [format "  %-52s offset=%s range=%s" $seg \
        [get_property -quiet offset $seg] [get_property -quiet range $seg]]
}

validate_bd_design
save_bd_design
puts "=== BD validated ==="

# ---------------------------------------------------------------- 顶层 wrapper
set bd_file [get_files system.bd]
set wrapper [make_wrapper -files $bd_file -top]
add_files -norecurse $wrapper
set_property top system_wrapper [current_fileset]
update_compile_order -fileset sources_1

# ---------------------------------------------------------------- 约束
set xdc [file join $script_dir constraints efhi_axu15eg.xdc]
if {[file exists $xdc]} {
    add_files -fileset constrs_1 -norecurse $xdc
    puts "=== constraints: $xdc ==="
}

# ---------------------------------------------------------------- 综合 / 实现
if {$do_synth} {
    launch_runs synth_1 -jobs $jobs
    wait_on_run synth_1
    if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {
        error "synth_1 未完成：status=[get_property STATUS [get_runs synth_1]]"
    }
    open_run synth_1
    report_utilization            -file [file join $script_dir rpt_util_synth.rpt]
    report_timing_summary -max_paths 10 -file [file join $script_dir rpt_timing_synth.rpt]
    report_ram_utilization        -file [file join $script_dir rpt_ram_synth.rpt]
    puts "=== SYNTH OK ==="
    if {$do_impl} {
        launch_runs impl_1 -to_step route_design -jobs $jobs
        wait_on_run impl_1
        open_run impl_1
        report_utilization            -file [file join $script_dir rpt_util_impl.rpt]
        report_timing_summary -max_paths 10 -file [file join $script_dir rpt_timing_impl.rpt]
        write_bitstream -force [file join $script_dir ${proj_name}.bit]
        puts "=== IMPL OK ==="
    }
}
puts "=== PROJECT DONE: $proj_dir ==="
