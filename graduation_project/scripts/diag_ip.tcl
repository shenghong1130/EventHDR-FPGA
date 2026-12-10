set ROOT [file normalize [file join [file dirname [info script]] ..]]
open_project [file join $ROOT fpga vivado_proj_t22 efhi_axu15eg.xpr]
catch { stop_runs [get_runs system_efhi_0_0_synth_1] }
set BD [file join $ROOT fpga vivado_proj_t22 efhi_axu15eg.srcs sources_1 bd system system.bd]
open_bd_design $BD
puts "===== report_ip_status ====="
catch { report_ip_status } e
puts $e
puts "===== get_ips in bd ====="
foreach ip [get_ips -quiet] { puts "  IP: $ip  vlnv=[get_property -quiet VLNV $ip]  locked=[get_property -quiet IS_LOCKED $ip]" }
puts "===== efhi_0 cell ip ====="
set c [get_bd_cells -quiet efhi_0]
if {$c ne ""} {
  puts "  cell VLNV = [get_property -quiet VLNV $c]"
  set ipobj [get_ips -quiet -of_objects $c]
  puts "  ipobj = $ipobj"
}
close_project