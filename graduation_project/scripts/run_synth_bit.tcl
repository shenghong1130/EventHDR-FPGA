# =============================================================================
# run_synth_bit.tcl -- 顶层综合 -> 实现 -> 出 bit
#
#   用法: vivado -mode batch -source fpga/run_synth_bit.tcl
#
#   背景：system_efhi_0_0_synth_1 这个 OOC run 之前被 stop_runs 强杀，rtd 文件
#        损坏、runme.bat 也没生成，get_runs 已认不出它。
#        ⇒ 改走顶层 synth_1（它会自动创建/驱动 OOC 子 run）。
#
#   ★batch 下 launch_runs 不启动子进程（见 fpga/BIT_LOG.md 历史记录），
#     所以本脚本只负责"准备好"，真正的执行要手动跑 runme.bat。
# =============================================================================
set ROOT [file normalize [file join [file dirname [info script]] ..]]
set XPR  [file join $ROOT fpga vivado_proj_t22 efhi_axu15eg.xpr]

open_project $XPR
puts "\[bit\] opened $XPR"

# ---- 清理损坏的 OOC run 目录（rtd 文件已被写坏）------------------------------
set _bad [file join $ROOT fpga vivado_proj_t22 efhi_axu15eg.runs system_efhi_0_0_synth_1]
if {[file exists $_bad] && ![llength [get_runs -quiet system_efhi_0_0_synth_1]]} {
    puts "\[bit\] removing stale run dir: $_bad"
    catch { file delete -force $_bad }
}

# ---- 打印所有 run 的状态 ----------------------------------------------------
puts "\[bit\] runs:"
foreach r [get_runs] {
    puts [format "    %-34s %-22s %s" $r \
        [get_property -quiet STATUS $r] [get_property -quiet PROGRESS $r]]
}

# ---- 启动顶层综合 -----------------------------------------------------------
catch { reset_run synth_1 }
if {[catch {launch_runs synth_1 -jobs 4} _e]} {
    puts "WARN: launch_runs synth_1 failed: $_e"
} else {
    puts "\[bit\] launched synth_1"
}
puts "\[bit\] synth_1 STATUS = [get_property -quiet STATUS [get_runs synth_1]]"
puts "\[bit\] synth_1 DIR    = [get_property -quiet DIRECTORY [get_runs synth_1]]"

close_project
puts "\[bit\] done -- now run: <runs>/synth_1/runme.bat"
