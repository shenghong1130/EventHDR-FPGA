# ============================================================================
#  gen_mig_example.tcl -- 生成 ddr4_0 的 example_design
#
#  目的：ddr4_0_sim_netlist.v 只含 MIG 控制器，**不含 DDR4 颗粒模型**。
#        BFM 模式下 init_calib_complete 需要颗粒模型在 c0_ddr4_* 上响应，
#        否则永远不拉高（实测 500us 仍为 0，ui_clk 正常翻转）。
#
#  官方颗粒模型例化代码在 example_design 里，生成后直接抄到 tb_board_mig.sv。
# ============================================================================

set ROOT "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai"
set XPR  "$ROOT/fpga/vivado_proj_t22/efhi_axu15eg.xpr"

puts "=== open project ==="
open_project $XPR

set ip [get_ips ddr4_0]
if {[llength $ip] == 0} {
    puts "ERROR: ddr4_0 not found"
    exit 1
}
puts "  ip = $ip"

puts "=== current targets ==="
foreach t [get_property -quiet TARGETS $ip] { puts "  target: $t" }

puts "=== generate example_design ==="
if {[catch {generate_target example $ip} e]} {
    puts "GENERATE-FAIL: $e"
    exit 1
}
puts "GEN-OK"

puts "=== resulting files ==="
set dirs [list \
    "$ROOT/fpga/vivado_proj_t22/efhi_axu15eg.srcs/sources_1/ip/ddr4_0" \
    "$ROOT/fpga/vivado_proj_t22/efhi_axu15eg.gen/sources_1/ip/ddr4_0" ]
foreach d $dirs {
    if {[file exists $d]} {
        foreach f [glob -nocomplain -directory $d *] {
            puts "  [file tail $f]"
        }
        foreach sub [glob -nocomplain -directory $d *] {
            if {[file isdirectory $sub]} {
                puts "  [file tail $sub]/ : [llength [glob -nocomplain -directory $sub *]] entries"
            }
        }
    }
}

close_project
exit 0
