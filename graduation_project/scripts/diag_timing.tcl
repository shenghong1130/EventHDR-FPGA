# 分析 phys_opt 后的时序：时钟域、WNS 归属、关键路径
set ROOT [file normalize [file join [file dirname [info script]] ..]]
set DCP [file join $ROOT fpga vivado_proj_t22 efhi_axu15eg.runs impl_1 efhi_axu15eg_top_physopt.dcp]
open_checkpoint $DCP
puts "===== report_clocks ====="
report_clocks -file [file join $ROOT msim clocks.rpt]
set fh [open [file join $ROOT msim clocks.rpt] r]
puts [read $fh]
close $fh
puts "===== timing summary (per clock) ====="
report_timing_summary -max_paths 1 -file [file join $ROOT msim ts.rpt]
set fh2 [open [file join $ROOT msim ts.rpt] r]
puts [read $fh2]
close $fh2
puts "===== worst 15 paths ====="
report_timing -max_paths 15 -sort_by group -input_pins -file [file join $ROOT msim paths.rpt]
set fh3 [open [file join $ROOT msim paths.rpt] r]
puts [read $fh3]
close $fh3
close_design
