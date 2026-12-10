# ============================================================================
#  add_usb0_factory.tcl —— 按 factory_vivado2020.1 的 USB0 配置写入 vivado_proj_t22
#   参照源：ZYNQ平台/factory_vivado2020.1/board_test.srcs/sources_1/bd/design_1/design_1.bd
#   只搬 USB0 七项；不启用 USB3、不改 SD0（保持 t22 现状）
# ============================================================================
set script_dir [file normalize [file dirname [info script]]]
open_project [file join $script_dir vivado_proj_t22 efhi_axu15eg.xpr]
open_bd_design [get_files system.bd]
set ps [get_bd_cells -quiet -filter {VLNV =~ "*zynq_ultra_ps_e*"}]

puts "=== 一次性写入 factory 的 USB0 配置 ==="
set rc [catch {
    set_property -dict [list \
        CONFIG.PSU__USB__RESET__MODE {Separate MIO Pin} \
        CONFIG.PSU__USB__RESET__POLARITY {Active Low} \
        CONFIG.PSU__USB0__RESET__ENABLE {1} \
        CONFIG.PSU__USB0__RESET__IO {MIO 32} \
        CONFIG.PSU__USB0__PERIPHERAL__ENABLE {1} \
        CONFIG.PSU__USB0__PERIPHERAL__IO {MIO 52 .. 63} \
        CONFIG.PSU__USB0_COHERENCY {0} \
        CONFIG.PSU__USB0__REF_CLK_SEL {Ref Clk1} \
        CONFIG.PSU__USB0__REF_CLK_FREQ {26} \
        CONFIG.PSU__CRL_APB__USB0_BUS_REF_CTRL__FREQMHZ {250} \
        CONFIG.PSU__CRL_APB__USB0_BUS_REF_CTRL__SRCSEL {IOPLL} \
    ] $ps
} emsg]
if {$rc} { puts "  设置异常: $emsg" }

if {[catch {validate_bd_design} e]} {
    puts "  validate 失败: $e"
} else {
    puts "  validate OK"
}
save_bd_design

puts "=== 保存后逐项读回 ==="
foreach p {PSU__USB0__PERIPHERAL__ENABLE PSU__USB0__PERIPHERAL__IO PSU__USB0__REF_CLK_SEL \
           PSU__USB0__REF_CLK_FREQ PSU__USB0_COHERENCY PSU__USB0__RESET__ENABLE PSU__USB0__RESET__IO \
           PSU__USB__RESET__MODE PSU__USB__RESET__POLARITY \
           PSU__CRL_APB__USB0_BUS_REF_CTRL__FREQMHZ PSU__CRL_APB__USB0_BUS_REF_CTRL__SRCSEL} {
    if {[catch {set v [get_property CONFIG.$p $ps]} e]} { set v "<err>" }
    puts "  $p = $v"
}
puts "=== 未动的（应为 t22 原值）==="
foreach p {PSU__USB3_0__PERIPHERAL__ENABLE PSU__SD0__PERIPHERAL__ENABLE PSU__SD0__GRP_POW__IO} {
    if {[catch {set v [get_property CONFIG.$p $ps]} e]} { set v "<未设置>" }
    puts "  $p = $v"
}

generate_target all [get_files system.bd]
close_project
puts "=== DONE ==="
