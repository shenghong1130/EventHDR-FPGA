# =============================================================================
# verify_dm_synth.tcl -- 只做最小验证：新 IP 的 OOC 综合能否解析 axi_datamover_core
#
#   用法: vivado -mode batch -source fpga/verify_dm_synth.tcl
#
#   步骤：
#     1) open_project（不新建）
#     2) update_ip_catalog -rebuild + upgrade_ip（把 efhi_0 升到刚打包的新 IP）
#     3) reset_run + launch_runs system_efhi_0_0_synth_1
#     4) 打印 launch 状态；真正的综合需要手动跑 runme.bat（batch 下 launch_runs
#        不启动子进程，见 fpga/BIT_LOG.md 的历史记录）
# =============================================================================
set ROOT [file normalize [file join [file dirname [info script]] ..]]
set XPR  [file join $ROOT fpga vivado_proj_t22 efhi_axu15eg.xpr]

if {![file exists $XPR]} { error "project not found: $XPR" }
open_project $XPR
puts "\[dm_synth\] opened $XPR"

# ---- 1) 刷新 IP catalog（ip_repo 里已是新打包的 efhi_preprocess_1.0）----------
update_ip_catalog -rebuild
puts "\[dm_synth\] ip catalog rebuilt"

# ---- 2) 升级 efhi_preprocess IP 实例 ----------------------------------------
# ★ 实际 IP 名是 system_efhi_0_0，不是 efhi_preprocess*（原写法永远返回空集合）
set _ips [get_ips -quiet -all *efhi*]
if {[llength $_ips] > 0} {
    foreach _ip $_ips {
        if {[get_property -quiet IS_LOCKED $_ip] eq "true"} { set_property IS_LOCKED false $_ip }
    }
    # ★ upgrade_ip 在本工程上会因 BD 的 sim_1 镜像条目报 12-3445（详见 add_mig_pl_ddr.tcl 注释）
    #   ⇒ 尝试即可，失败不中断；真实升级请 GUI 打开 system.bd 手动做
    foreach _ip $_ips {
        if {[catch {upgrade_ip $_ip} _e]} {
            puts "\[dm_synth\] upgrade_ip 跳过（$_ip）：BD 在 sim_1 有 AutoDisabled 镜像条目"
        } else {
            puts "\[dm_synth\] upgraded: $_ip"
        }
    }
} else {
    puts "WARN: no efhi_preprocess IP instance found"
}

# ---- 3) 打印 BD 里 efhi_0 的接口（确认新主口是否出现）------------------------
set BD_SRC [file join $ROOT fpga vivado_proj_t22 efhi_axu15eg.srcs sources_1 bd system system.bd]
if {[file exists $BD_SRC]} {
    open_bd_design $BD_SRC
    set intfs [get_bd_intf_pins -quiet -of_objects [get_bd_cells -quiet efhi_0]]
    puts "\[dm_synth\] efhi_0 interfaces:"
    foreach i $intfs { puts "    $i" }
    if {[catch {validate_bd_design} _e2]} {
        puts "WARN: validate_bd_design failed: $_e2"
    } else {
        puts "\[dm_synth\] bd validated"
    }
    save_bd_design
    close_bd_design [current_bd_design]
}

# ---- 4) 重置并启动 OOC 综合 -------------------------------------------------
catch { reset_run system_efhi_0_0_synth_1 }
if {[catch {launch_runs system_efhi_0_0_synth_1 -jobs 4} _e3]} {
    puts "WARN: launch_runs failed: $_e3"
} else {
    puts "\[dm_synth\] launched system_efhi_0_0_synth_1"
}
set st [get_property -quiet STATUS [get_runs system_efhi_0_0_synth_1]]
puts "\[dm_synth\] STATUS = $st"
set dir [get_property -quiet DIRECTORY [get_runs system_efhi_0_0_synth_1]]
puts "\[dm_synth\] RUN DIR = $dir"
puts "\[dm_synth\] next: run $dir/runme.bat manually"

close_project
puts "\[dm_synth\] done"
