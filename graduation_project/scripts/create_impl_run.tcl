# =============================================================================
# create_impl_run.tcl —— 从已有的 synth_1 dcp 创建实现 run
#
# 背景：synth_1 是用 runme.bat 手动跑的（launch_runs 在 batch 模式不启动子进程，
#       见台账 §154），所以 gen_run.xml 里的 STATUS 仍停在 Scripts Generated。
#       ⇒ create_run -parent_run 会因为"父 run 未完成"报错，必须先强制标记。
#
# 用法：vivado -mode batch -source create_impl_run.tcl
#       跑完手动执行：cd .runs/impl_1 && runme.bat
# =============================================================================

set here [file normalize [file dirname [info script]]]
set root [file normalize [file join $here ".."]]
set proj [file join $root "fpga" "vivado_proj_t22" "efhi_axu15eg.xpr"]
set runs [file join $root "fpga" "vivado_proj_t22" "efhi_axu15eg.runs"]
set dcp  [file join $runs "synth_1" "efhi_axu15eg_top.dcp"]

puts "\[impl\] 工程: $proj"
puts "\[impl\] dcp : $dcp"

if {![file exists $proj]} { error "工程不存在：$proj" }
if {![file exists $dcp]}  { error "synth_1 的 dcp 不存在（先跑 synth_1/runme.bat）：$dcp" }

open_project $proj

# ---- 1. 强制标记 synth_1 完成（它确实跑完了，只是状态没回写）
#   ★ STATUS 的合法值是**连写**的：synth_designComplete / synth_designRunning /
#     opt_designComplete / routed / write_bitstreamComplete ...
#     写成 `synth_design Complete`（带空格）会被 Vivado 当成两个参数
#     ⇒ ERROR: [Common 17-161] Invalid option value 'Complete' specified for 'objects'.
set synth_run [get_runs -quiet synth_1]
if {[llength $synth_run] == 0} { error "找不到 synth_1 run" }
set_property STATUS synth_designComplete $synth_run
puts "\[impl\] synth_1 STATUS := synth_designComplete（强制）"

# ---- 2. 删除并重建 impl_1
set impl_run [get_runs -quiet impl_1]
if {[llength $impl_run] > 0} {
    delete_run -quiet impl_1
    puts "\[impl\] 已删除旧的 impl_1"
}
create_run impl_1 -flow "Vivado Implementation 2022.2" -parent_run synth_1
puts "\[impl\] impl_1 已创建"

# ---- 3. bitstream 输出路径（与历史交付位置一致）
set bt [get_filesets -quiet impl_1]
if {[llength $bt] > 0} {
    # 不改路径，默认落在 impl_1/efhi_axu15eg_top.bit，跑完手工拷到 fpga/jtag/
    puts "\[impl\] bitstream 默认输出：$runs\\impl_1\\efhi_axu15eg_top.bit"
}

# ---- 4. 列出 impl_1 目录中的启动脚本
set impl_dir [file join $runs "impl_1"]
foreach f {runme.bat runme.sh} {
    set p [file join $impl_dir $f]
    if {[file exists $p]} { puts "\[impl\] 启动脚本: $p" }
}

close_project
puts "\[impl\] 完成。下一步：cd \"$impl_dir\" 然后执行 runme.bat"
