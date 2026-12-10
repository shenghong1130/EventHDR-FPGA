# 把 efhi_axu15eg.xdc 设为 PROCESSING_ORDER = LATE
#
# 背景（2026-10-29 实测）：
#   该文件里的 set_clock_groups -asynchronous 需要 clk_pl_0 与 sys_clk_clk_p，
#   但顶层 XDC 加载时日志显示 "No clocks found" —— 这两个时钟都在它之后才创建
#   （clk_pl_0 来自 BD 的 PS PL_CLK_0 派生、sys_clk_clk_p 来自 axu15eg_pl_ddr4.xdc:25）。
#   ⇒ set_clock_groups 被 Vivado 拒绝：
#        [12-4739] No valid object(s) found
#        [12-5201] cannot set the clock group when only one non-empty group remains
#   ⇒ CDC 约束完全没生效（WNS 从 -6.022 恶化到 -7.093 / TNS 从 -16543 恶化到 -28304）。
#
# PROCESSING_ORDER = LATE 让该文件在所有 XDC 之后解析，那时两个时钟都已存在。

set ROOT [file normalize [file join [file dirname [info script]] ..]]
set XPR  [file join $ROOT fpga vivado_proj_t22 efhi_axu15eg.xpr]
open_project $XPR

set f [get_files -quiet efhi_axu15eg.xdc]
if {$f eq ""} {
    puts "ERROR: efhi_axu15eg.xdc not found in project"
    close_project
    exit 1
}
puts "=== file: $f"
puts "=== old PROCESSING_ORDER: [get_property -quiet PROCESSING_ORDER $f]"
set_property PROCESSING_ORDER LATE $f
puts "=== new PROCESSING_ORDER: [get_property -quiet PROCESSING_ORDER $f]"

close_project
puts "=== done ==="
