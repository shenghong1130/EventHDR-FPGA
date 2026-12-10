set ROOT [file normalize [file join [file dirname [info script]] ..]]
set XPR [file join $ROOT fpga vivado_proj_t22 efhi_axu15eg.xpr]
open_project $XPR
puts {[impl] opened}
catch { reset_run impl_1 }
if {[catch {launch_runs impl_1 -to_step write_bitstream -jobs 4} e]} { puts {WARN: launch failed: $e} }
puts {[impl] STATUS = [get_property -quiet STATUS [get_runs impl_1]]}
puts {[impl] DIR = [get_property -quiet DIRECTORY [get_runs impl_1]]}
close_project
puts {[impl] done}