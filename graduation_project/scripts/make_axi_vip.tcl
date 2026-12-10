# ============================================================================
#  make_axi_vip.tcl -- 为「不用 PS VIP」的板级 TB 生成两个官方 VIP
#
#  目的（用户要求）：
#    去掉 BD 里的 zynq_ultra_ps_e_vip（PS VIP），改用
#      * AXI4-Lite MASTER VIP   → 替代 PS 的 M_AXI_HPM0_FPD（写 IP 寄存器）
#      * AXI4 slave memory      → 替代 PS 的 S_AXI_HP0_FPD（PS DDR）
#
#  说明：axi_vip 的 HDL 是加密的，类的 interface 类型必须由 create_ip 生成，
#        手写无法得到正确的 interface 绑定。生成的 .xci 只进 sim_1，
#        不参与 BD、不影响综合与 bit。
# ============================================================================

set ROOT "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai"
set XPR  "$ROOT/fpga/vivado_proj_t22/efhi_axu15eg.xpr"

open_project $XPR

# ---------------------------------------------------------------- AXI4-Lite master
set mst axi_vip_axil_mst
if {[llength [get_ips -quiet $mst]] == 0} {
    puts "=== create_ip $mst (AXI4-Lite MASTER) ==="
    if {[catch {
        create_ip -name axi_vip -vendor xilinx.com -library ip -version 1.1 \
                  -module_name $mst -dir "$ROOT/fpga/vivado_proj_t22/efhi_axu15eg.srcs/sources_1/ip"
    } e]} {
        puts "CREATE-FAIL: $e"
        close_project; exit 1
    }
} else {
    puts "=== $mst already exists ==="
}

set ip [get_ips $mst]
puts "=== available CONFIG keys (axi_vip) ==="
foreach p [list_property $ip] {
    if {[string match "CONFIG.*" $p]} { puts "  $p = [get_property $p $ip]" }
}

close_project
exit 0
