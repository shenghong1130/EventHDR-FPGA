# ============================================================================
#  add_usb3_v20.tcl —— 在 t31v20 上补齐 USB3.0（按 factory_vivado2020.1）
#    factory: USB3_0 PERIPHERAL__ENABLE=1 / IO=GT Lane1 / CRL_APB__USB3__ENABLE=1
#             USB3_DUAL_REF_CTRL = 20 MHz IOPLL
#    另尝试补 USB0 的 REF_CLK_SEL/FREQ（2022.2 里被判定 disabled，2020.1 再试一次）
# ============================================================================
set script_dir [file normalize [file dirname [info script]]]
open_project [file join $script_dir vivado_proj_t31v20 t31v20.xpr]
open_bd_design [get_files -quiet -filter {NAME =~ *system.bd}]
set ps [get_bd_cells -quiet -filter {VLNV =~ "*zynq_ultra_ps_e*"}]

proc try_set {ps p v} {
    if {[catch {set_property $p $v $ps} e]} {
        puts "  SETFAIL $p = $v  ($e)"
    } else {
        if {[catch {set cur [get_property $p $ps]} e2]} { set cur "<err>" }
        puts "  SETOK   $p = $cur"
    }
}

puts "=== 1) USB3.0（按 factory）==="
try_set $ps CONFIG.PSU__USB3_0__EMIO__ENABLE            {0}
try_set $ps CONFIG.PSU__USB3_0__PERIPHERAL__ENABLE      {1}
try_set $ps CONFIG.PSU__USB3_0__PERIPHERAL__IO          {GT Lane1}
try_set $ps CONFIG.PSU__CRL_APB__USB3__ENABLE           {1}
try_set $ps CONFIG.PSU__CRL_APB__USB3_DUAL_REF_CTRL__FREQMHZ {20}
try_set $ps CONFIG.PSU__CRL_APB__USB3_DUAL_REF_CTRL__SRCSEL  {IOPLL}
try_set $ps CONFIG.PSU__USE__USB3_0_HUB                 {0}
try_set $ps CONFIG.PSU__USE__USB3_1_HUB                 {0}

puts "=== 2) 再试 USB0 参考时钟（2022.2 里是 disabled）==="
try_set $ps CONFIG.PSU__USB0__REF_CLK_SEL  {Ref Clk1}
try_set $ps CONFIG.PSU__USB0__REF_CLK_FREQ {26}

if {[catch {validate_bd_design} e]} { puts "VALIDATE-FAIL $e" } else { puts "VALIDATE-OK" }
save_bd_design

puts "=== 3) 保存后复核 ==="
foreach p {PSU__USB3_0__PERIPHERAL__ENABLE PSU__USB3_0__PERIPHERAL__IO PSU__CRL_APB__USB3__ENABLE
           PSU__CRL_APB__USB3_DUAL_REF_CTRL__FREQMHZ PSU__USB0__REF_CLK_SEL PSU__USB0__REF_CLK_FREQ} {
    if {[catch {set v [get_property CONFIG.$p $ps]} e]} { set v "<err>" }
    puts "  READ $p = $v"
}
if {[catch {close_bd_design [current_bd_design]} e]} { }
close_project
puts "=== DONE ==="
