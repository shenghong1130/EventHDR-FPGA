# =============================================================================
# add_dm_axim.tcl -- 把 IP 的 M_AXI_EV / M_AXI_APS 接进现有 BD
#
#   用法: vivado -mode batch -source fpga/add_dm_axim.tcl
#
#   步骤：
#     1) open_project（不新建）
#     2) update_ip_catalog -rebuild（ip_repo 里已是新打包的 efhi_preprocess_1.0）
#     3) 解锁 + upgrade_ip system_efhi_0_0（BD 里的 IP 包装，新主口在升级后出现）
#     4) axi_smc_data 的 NUM_SI 1 -> 3
#     5) efhi_0/M_AXI_EV -> S01_AXI, efhi_0/M_AXI_APS -> S02_AXI
#     6) validate + save
#
#   地址：三条 SI 共享同一个 MI0(-> HP0)，地址空间本来就不重叠
#         （EV 0x0100_0000 / APS 0x0200_0000 / OUT 0x0700_0000+），
#         SmartConnect 按 SI 独立建通道，不需额外 assign_bd_address。
# =============================================================================
set ROOT [file normalize [file join [file dirname [info script]] ..]]
set XPR  [file join $ROOT fpga vivado_proj_t22 efhi_axu15eg.xpr]
set BD   "system"

if {![file exists $XPR]} { error "project not found: $XPR" }
open_project $XPR
puts "\[dm_axim\] opened $XPR"

# ---- 1) 刷新 IP catalog ------------------------------------------------------
update_ip_catalog -rebuild
puts "\[dm_axim\] ip catalog rebuilt"

# ---- 2) 解锁并升级 BD 里的 IP 包装 ------------------------------------------
set _ip [get_ips -quiet system_efhi_0_0]
if {$_ip eq ""} { error "system_efhi_0_0 not found" }
if {[get_property -quiet IS_LOCKED $_ip] eq "true"} {
    set_property IS_LOCKED false $_ip
    puts "\[dm_axim\] unlocked $_ip"
}
if {[catch {upgrade_ip $_ip} _e]} {
    puts "WARN: upgrade_ip failed: $_e"
} else {
    puts "\[dm_axim\] upgraded $_ip  (VLNV=[get_property -quiet VLNV $_ip])"
}

# ---- 3) 打开 BD --------------------------------------------------------------
set BD_SRC [file join $ROOT fpga vivado_proj_t22 efhi_axu15eg.srcs sources_1 bd $BD ${BD}.bd]
if {![file exists $BD_SRC]} { error "BD source not found: $BD_SRC" }
open_bd_design $BD_SRC

puts "\[dm_axim\] efhi_0 interfaces after upgrade:"
foreach i [get_bd_intf_pins -quiet -of_objects [get_bd_cells -quiet efhi_0]] { puts "    $i" }

# ---- 4) SmartConnect 扩到 3 个 SI -------------------------------------------
set smc [get_bd_cells -quiet axi_smc_data]
if {$smc eq ""} { error "axi_smc_data not found" }
set_property -dict [list CONFIG.NUM_SI {3}] $smc
puts "\[dm_axim\] axi_smc_data NUM_SI => 3"

# ---- 4b) 频率对齐 ----------------------------------------------------------
#   ★报错现象（实测）：BD 41-237 FREQ_HZ does not match between
#     /axi_smc_data/S01_AXI(99999001) and /efhi_0/M_AXI_EV(100000000)
#   原因：wrapper 里 M_AXI_EV/M_AXI_APS 的 X_INTERFACE_PARAMETER 没带 FREQ_HZ，
#         打包后 Vivado 给默认 100 MHz；而 S01/S02 从 pl_clk0 推出 99999001。
#   ⇒ 在 BD 侧显式对齐到与 clk 相同（99999001）。
foreach _p {M_AXI M_AXI_EV M_AXI_APS} {
    set _pin [get_bd_intf_pins -quiet efhi_0/$_p]
    if {$_pin ne ""} {
        catch { set_property -dict [list CONFIG.FREQ_HZ {99999001}] $_pin }
        puts "\[dm_axim\] FREQ_HZ(ehfi_0/$_p) = [get_property -quiet CONFIG.FREQ_HZ $_pin]"
    }
}

# ---- 5) 接线 ----------------------------------------------------------------
foreach {src dst} {efhi_0/M_AXI_EV axi_smc_data/S01_AXI \
                   efhi_0/M_AXI_APS axi_smc_data/S02_AXI} {
    if {[llength [get_bd_intf_pins -quiet $src]] == 0} {
        puts "WARN: pin $src missing, skip"
        continue
    }
    if {[catch {connect_bd_intf_net [get_bd_intf_pins $src] [get_bd_intf_pins $dst]} _e2]} {
        puts "WARN: connect $src -> $dst failed: $_e2"
    } else {
        puts "\[dm_axim\] connected $src -> $dst"
    }
}

# ---- 6) 校验 + 保存 ----------------------------------------------------------
if {[catch {validate_bd_design} _e3]} {
    puts "WARN: validate_bd_design failed: $_e3"
} else {
    puts "\[dm_axim\] bd validated"
}
save_bd_design
close_bd_design [current_bd_design]

# ---- 7) 让新 IP 生成输出产物 ------------------------------------------------
if {[catch {generate_target all [get_files $BD_SRC]} _e4]} {
    puts "WARN: generate_target failed: $_e4"
} else {
    puts "\[dm_axim\] generate_target done"
}

close_project
puts "\[dm_axim\] done"
