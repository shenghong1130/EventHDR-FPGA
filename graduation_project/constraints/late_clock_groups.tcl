# =============================================================================
# 实现阶段（时钟已存在）补加异步时钟分组
#
# 背景：efhi_axu15eg.xdc 里的 set_clock_groups 在【综合】阶段就被求值，
#       当时 clk_pl_0 / sys_clk_clk_p 都还没创建 ⇒ 两个 -group 都是空集
#       ⇒ 报 [12-4739] No valid object(s) found ⇒ 整条约束失效
#       ⇒ 所有 CDC（XPM 异步 FIFO gray 码、跨域 RAM）被当同步路径分析
#       ⇒ 15EG 上实测 WNS -8.254 ns / 87,972 个端点违例（全部是假违例）
#
# 用法：挂到 impl_1 的 STEPS.OPT_DESIGN.TCL.PRE，此时时钟已建立。
# =============================================================================

set g_ps  [get_clocks -quiet -include_generated_clocks clk_pl_0]
set g_ddr [get_clocks -quiet -include_generated_clocks sys_clk_clk_p]

puts "LATE-CG: clk_pl_0 组 =[llength $g_ps] 个，sys_clk 组 =[llength $g_ddr] 个"

if {[llength $g_ps] > 0 && [llength $g_ddr] > 0} {
    if {[catch { set_clock_groups -asynchronous -group $g_ps -group $g_ddr } e]} {
        puts "LATE-CG-ERR $e"
    } else {
        puts "LATE-CG-OK"
    }
} else {
    puts "LATE-CG-SKIP（时钟未找到，跳过以免整条失效）"
}
