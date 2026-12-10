# =============================================================================
# elab_check.tcl —— WP5：只做 RTL elaboration，快速验证顶层端口/连线
#
#   比跑完整综合快得多（1~2 分钟），能立刻暴露：
#     · 模块找不到（system_wrapper / ddr4_0）
#     · 端口名不匹配（app_* / c0_ddr4_*）
#     · IBUFDS / BUFG 原语使用错误
#     · 位宽不匹配
#   MIG 在 -rtl 阶段是黑盒（实体在 OOC 的 dcp 里），但端口信息来自 IP 定义。
# =============================================================================

set ROOT [file normalize [file join [file dirname [info script]] ..]]
set XPR  [file join $ROOT fpga/vivado_proj_t22 efhi_axu15eg.xpr]

open_project $XPR
puts "\[elab\] 已打开工程，top = [get_property top [current_fileset]]"

# 确保 ddr4_0 的产物已生成（instantiation_template + synthesis）
set _ips [get_ips -quiet ddr4_0]
if {[llength $_ips] > 0} {
    generate_target {instantiation_template synthesis} $_ips
    puts "\[elab\] ddr4_0 generate_target 完成"
} else {
    puts "\[elab\] \[错误\] 工程里找不到 ddr4_0"
}

# 只做 RTL elaboration
if {[catch {
    synth_design -rtl -name rtl_elab -top efhi_axu15eg_top
    puts "\[elab\] ===== RTL elaboration PASS ====="
} err]} {
    puts "\[elab\] ===== RTL elaboration FAIL ====="
    puts "\[elab\] $err"
}

close_project
