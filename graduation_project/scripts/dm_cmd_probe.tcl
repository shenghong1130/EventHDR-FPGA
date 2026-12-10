# =============================================================================
# dm_cmd_probe.tcl —— 在 Vivado/xsim 里实证校验 DataMover 72bit 命令字位域
#   ModelSim 不可行：DataMover 的 VHDL 依赖 unisim/xpm/fifo_generator_v13_2_7/
#   lib_cdc_v1_0_2/axi_datamover_v5_1_29 等已编译库，只有 Vivado 能提供。
# =============================================================================
set here [file normalize [file dirname [info script]]]
set root [file normalize [file join $here ".."]]
set pdir [file join $here "dm_probe_sim"]
file delete -force $pdir
create_project dm_cmd_probe $pdir -part xczu15eg-ffvb1156-2-e -force
file mkdir [file join $pdir "ip"]

create_ip -name axi_datamover -vendor xilinx.com -library ip -version 5.1 \
          -module_name dm256 -dir [file join $pdir "ip"]
set ip [get_ips dm256]
set_property -dict [list \
  CONFIG.c_include_mm2s {Full} \
  CONFIG.c_include_s2mm {Full} \
  CONFIG.c_m_axi_mm2s_data_width {256} \
  CONFIG.c_m_axis_mm2s_tdata_width {256} \
  CONFIG.c_m_axi_s2mm_data_width {256} \
  CONFIG.c_s_axis_s2mm_tdata_width {256} \
  CONFIG.c_mm2s_burst_size {64} \
  CONFIG.c_s2mm_burst_size {64}] $ip
generate_target simulation $ip

add_files -norecurse -fileset sim_1 [file join $root "rtl" "tb" "dm256_shim.vhd"]
add_files -norecurse -fileset sim_1 [file join $root "rtl" "tb" "tb_dm_cmd.sv"]
set_property file_type {VHDL}          [get_files [file join $root "rtl" "tb" "dm256_shim.vhd"]]
set_property file_type {SystemVerilog} [get_files [file join $root "rtl" "tb" "tb_dm_cmd.sv"]]
set_property top tb_dm_cmd [get_filesets sim_1]
update_compile_order -fileset sim_1

puts "\n===== launch_simulation ====="
# ★关键：Vivado 自动生成的 tb_dm_cmd.tcl 里只有 `run 1000ns`，
#   用例需要几十 µs ⇒ 不改这里会表现为"仿真在第一个用例就停住"（无任何输出）。
set_property -name {xsim.simulate.runtime} -value {all} -objects [get_filesets sim_1]
catch { launch_simulation -simset sim_1 -mode behavioral } err
if {$err ne ""} { puts "launch 返回：$err" }

set logs {}
foreach f [glob -nocomplain -directory $pdir -types f -recurse *.log] {
    lappend logs $f
}
puts "\n===== 日志文件 ====="
foreach f $logs { puts "  $f  $([file size $f]) B" }

set hit 0
foreach f $logs {
    set fh [open $f r]; set txt [read $fh]; close $fh
    if {[string match "*DM_CMD_LAYOUT*" $txt]} {
        set hit 1
        puts "\n===== 自检结果（$f）====="
        foreach ln [split $txt "\n"] {
            if {[string match "*[PASS]*" $ln] || [string match "*[FAIL]*" $ln] || \
                [string match "*SUMMARY*" $ln] || [string match "*DM_CMD_LAYOUT*" $ln]} {
                puts [string trim $ln]
            }
        }
    }
}
if {!$hit} {
    puts "\n===== 未找到自检输出，打印最后日志尾部 ====="
    if {[llength $logs] > 0} {
        set f [lindex $logs end]
        puts "文件: $f"
        set fh [open $f r]; set txt [read $fh]; close $fh
        set L [split $txt "\n"]
        set n [expr {[llength $L] - 70}]
        if {$n < 0} { set n 0 }
        for {set i $n} {$i < [llength $L]} {incr i} { puts "  [string trim [lindex $L $i]]" }
    }
}
close_project
puts "\n[probe] 结束"
