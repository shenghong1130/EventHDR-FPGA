# =============================================================================
# probe_datamover.tcl —— 生成 256bit / MM2S+Full + S2MM+Full 的 DataMover，
#   然后从 .veo 实例化模板里取**真实端口名与位宽**（这是唯一权威来源）。
#
# 已知（从上一轮报错学到）：
#   · c_include_mm2s / c_include_s2mm 的合法值是 Full / Basic（不是 1/0）
#   · c_mm2s_burst_size / c_s2mm_burst_size 合法值 2,4,8,16,32,64（上限 64）
#   · DRE 默认 disabled，需先开 include 才能设
# =============================================================================
set here [file normalize [file dirname [info script]]]
set pdir [file join $here "dm_probe"]
file delete -force $pdir
file mkdir [file join $pdir "ip"]
create_project dm_probe $pdir -part xczu15eg-ffvb1156-2-e -force
create_ip -name axi_datamover -vendor xilinx.com -library ip -version 5.1 \
          -module_name dm256 -dir [file join $pdir "ip"]
set ip [get_ips dm256]

# 逐个设，失败就打印出来继续（不同参数之间有依赖，顺序很关键）
proc tryset {ip key val} {
    if {[catch {set_property $key $ip} cur]} { set cur "<n/a>" }
    if {[catch {set_property $key $val $ip} err]} {
        puts "  \[FAIL\] $key = $val   (cur=$cur)"
    } else {
        puts "  \[ OK \] $key = $val   (was $cur)"
    }
}

puts "\n========== 逐步配置 =========="
tryset $ip CONFIG.c_include_mm2s       Full
tryset $ip CONFIG.c_include_s2mm       Full
tryset $ip CONFIG.c_m_axi_mm2s_data_width 256
tryset $ip CONFIG.c_m_axis_mm2s_tdata_width 256
tryset $ip CONFIG.c_m_axi_s2mm_data_width 256
tryset $ip CONFIG.c_s_axis_s2mm_tdata_width 256
tryset $ip CONFIG.c_mm2s_burst_size    64
tryset $ip CONFIG.c_s2mm_burst_size    64
tryset $ip CONFIG.c_include_mm2s_dre   1
tryset $ip CONFIG.c_include_s2mm_dre   1

puts "\n========== 配置后的关键值 =========="
foreach k {c_include_mm2s c_include_s2mm c_m_axi_mm2s_data_width c_m_axis_mm2s_tdata_width \
           c_m_axi_s2mm_data_width c_s_axis_s2mm_tdata_width \
           c_mm2s_burst_size c_s2mm_burst_size c_include_mm2s_dre c_include_s2mm_dre \
           c_mm2s_btt_used c_s2mm_btt_used c_m_axi_mm2s_addr_width c_m_axi_s2mm_addr_width} {
    if {![catch {set_property "CONFIG.$k" $ip} v]} { puts "  $k = $v" }
}

if {[catch {generate_target all $ip} err]} {
    puts "\n\[警告\] generate_target 失败：$err"
}

puts "\n========== .veo 端口模板 =========="
set veo ""
catch { set veo [file join $pdir "ip" "dm256" "dm256.veo"] }
if {![file exists $veo]} {
    set found [glob -nocomplain -directory $pdir -types f -recurse "*.veo"]
    if {[llength $found] > 0} { set veo [lindex $found 0] }
}
if {[file exists $veo]} {
    puts "  文件: $veo"
    set fh [open $veo r]; set i 0
    while {[gets $fh line] >= 0} {
        if {[string match "*.s_axis_*" $line] || [string match "*.m_axis_*" $line] || \
            [string match "*.m_axi_*" $line] || [string match "*.cmd_*" $line]} {
            puts "  [string trim $line]"
            incr i
        }
        if {$i > 120} { break }
    }
    close $fh
} else {
    puts "  \[警告\] 找不到 .veo"
}

close_project
puts "\n\[probe\] 完成"
