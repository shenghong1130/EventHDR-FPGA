# =============================================================================
# set_top.tcl —— WP5：把手写顶层 efhi_axu15eg_top 加入工程并设为 TopModule
#
#   为什么需要手工顶层：MIG 的 native UI（app_*）**无法在 BD 里例化**（BD 内
#   AxiSelection 是 disabled parameter，被强制成 AXI 模式）。所以 MIG 放在
#   BD 之外的 RTL 层，由本顶层把 BD（system_wrapper）与 MIG（ddr4_0）接起来。
#
#   本脚本只做「工程结构」改动（add_files / set_property top / 加 xdc），
#   不 reset_run、不综合，跑完可反复执行。
# =============================================================================

set ROOT [file normalize [file join [file dirname [info script]] ..]]
set XPR  [file join $ROOT fpga/vivado_proj_t22 efhi_axu15eg.xpr]

if {![file exists $XPR]} { error "工程不存在：$XPR" }
open_project $XPR
puts "\[set_top\] 已打开 $XPR"

# ------------------------------------------------------------------ 1. BD wrapper
#   `.gen/.../hdl/system_wrapper.v` 是 BD 的实例化壳。之前 make_wrapper 没带
#   -import（因为文件已存在就跳过了）⇒ 它只在 .gen 里，**不在工程 sources 中**。
set WRAP [file join $ROOT fpga/vivado_proj_t22 efhi_axu15eg.gen sources_1 bd system hdl system_wrapper.v]
if {![file exists $WRAP]} { error "wrapper 不存在：$WRAP（先跑 gen_bd_wrapper.tcl）" }
if {[llength [get_files -quiet system_wrapper.v]] == 0} {
    add_files -norecurse $WRAP
    puts "\[set_top\] 已加入 system_wrapper.v"
} else {
    puts "\[set_top\] system_wrapper.v 已在工程中"
}

# ------------------------------------------------------------------ 2. 手写顶层
set TOPV [file join $ROOT fpga/rtl efhi_axu15eg_top.v]
if {![file exists $TOPV]} { error "顶层不存在：$TOPV" }
if {[llength [get_files -quiet efhi_axu15eg_top.v]] == 0} {
    add_files -norecurse $TOPV
    puts "\[set_top\] 已加入 efhi_axu15eg_top.v"
} else {
    puts "\[set_top\] efhi_axu15eg_top.v 已在工程中"
}

# ------------------------------------------------------------------ 3. 设顶层
set_property top efhi_axu15eg_top [current_fileset]
puts "\[set_top\] TopModule = [get_property top [current_fileset]]"

# ------------------------------------------------------------------ 4. PL DDR4 约束
set XDC [file join $ROOT fpga/constraints axu15eg_pl_ddr4.xdc]
if {![file exists $XDC]} { error "约束不存在：$XDC" }
if {[llength [get_files -quiet axu15eg_pl_ddr4.xdc]] == 0} {
    add_files -fileset constrs_1 -norecurse $XDC
    puts "\[set_top\] 已加入 axu15eg_pl_ddr4.xdc"
} else {
    puts "\[set_top\] axu15eg_pl_ddr4.xdc 已在工程中"
}

# ------------------------------------------------------------------ 5. 整理编译顺序
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

# 打印顶层源清单，便于核对
puts "\[set_top\] === sources_1 顶层相关文件 ==="
foreach f [get_files -of_objects [get_filesets sources_1]] {
    set n [file tail $f]
    if {[regexp {system_wrapper|efhi_axu15eg_top|ddr4_0\.xci|efhi_preprocess\.xci} $n]} {
        puts "    $n"
    }
}

close_project
puts "\[set_top\] 完成。下一步：综合（先 OOC 再顶层）"
