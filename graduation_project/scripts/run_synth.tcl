# =============================================================================
# run_synth.tcl —— WP5：跑顶层综合（会自动先做 BD 与 IP 的 OOC）
#
#   ★为什么不能用 `synth_design -rtl`：BD 的 `.gen/synth/system.v` 是**综合视图**，
#     IP（system_efhi_0_0 等）以 OOC dcp 引用，`-rtl` 不处理 OOC ⇒ 报
#     "module 'system_efhi_0_0' not found"。必须走 project 模式的 synth_1 run。
# =============================================================================

set ROOT [file normalize [file join [file dirname [info script]] ..]]
set XPR  [file join $ROOT fpga/vivado_proj_t22 efhi_axu15eg.xpr]

open_project $XPR
puts "\[run\] top = [get_property top [current_fileset]]"

reset_run synth_1
launch_runs synth_1 -jobs 8
puts "\[run\] synth_1 已启动，开始轮询…"

set sec 0
while {1} {
    set prog [get_property PROGRESS [get_runs synth_1]]
    set stat [get_property STATUS   [get_runs synth_1]]
    puts "\[run\] \[$sec s\] PROGRESS=$prog  STATUS=$stat"
    if {$prog eq "100%"} { break }
    if {[string match "*ERROR*" $stat]} { break }
    if {$sec >= 2400} { puts "\[run\] 超时 40 分钟，退出"; break }
    after 60000
    incr sec 60
}

puts "\[run\] ===== 最终 ====="
puts "\[run\] PROGRESS = [get_property PROGRESS [get_runs synth_1]]"
puts "\[run\] STATUS   = [get_property STATUS   [get_runs synth_1]]"

if {[get_property PROGRESS [get_runs synth_1]] eq "100%"} {
    open_run synth_1
    puts "\[run\] === 刷板前闸门 ==="
    puts "\[run\] scan_done pins: [llength [get_pins -hier -quiet *scan_done*]]"
    puts "\[run\] hot_en    pins: [llength [get_pins -hier -quiet *hot_en*]]"
    puts "\[run\] MIG u_mig 存在: [llength [get_cells -hier -quiet *u_mig*]]"
    puts "\[run\] ui_clk 域 cell 数: [llength [get_cells -hier -quiet -filter {IS_SEQUENTIAL==1}]]"
}

close_project
