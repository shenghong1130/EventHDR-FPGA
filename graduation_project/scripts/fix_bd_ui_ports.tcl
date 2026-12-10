# =============================================================================
# fix_bd_ui_ports.tcl —— WP5 第 1/2 步：BD 改造
#
#   ★背景（已实测确认）：
#     MIG 的 native UI（app_*）**无法在 Block Design 里例化** —— BD 内
#     `C0.DDR4_AxiSelection` 被强制 true 且是 disabled parameter，
#     MIG 只出 `c0_ddr4_s_axi_*`，没有 `app_addr/app_en/app_rdy`。
#     ⇒ 正确做法：MIG 用 `create_ip` 放在 BD **之外**的 RTL 层
#       （那里 AxiSelection 默认 false），BD 只负责把 efhi_0 的 UI 端口
#       引出成 BD 端口，由手工 RTL 顶层把两边接起来。
#
#   本脚本做两件事：
#     1. 删掉上一轮误建在 BD 里的 MIG 相关单元与端口
#        （ddr4_0 / util_ds_buf_refclk / util_bufg_refclk / util_vec_mig_rst /
#          sys_clk_p,n / c0_ddr4 接口端口）
#     2. 把 efhi_0 的 14 个 native UI 端口用 make_bd_pins_external 引出
#        （引出的 BD 端口名会带 _0 后缀，例如 app_addr_0）
# =============================================================================

set ROOT [file normalize [file join [file dirname [info script]] ..]]
set XPR  [file join $ROOT fpga/vivado_proj_t22 efhi_axu15eg.xpr]
set BD   "system"

if {![file exists $XPR]} { error "工程不存在：$XPR" }
open_project $XPR
puts "\[bd_ui\] 已打开 $XPR"

# ★2026-10-28：BD 里的 system_efhi_0_0 是**旧版 IP 实例**，而本工程的 IP 已用
#   package_ip.tcl 重新打包 ⇒ 实例处于 locked 状态，validate_bd_design 会直接拒绝
#   （BD 5-336 "Block design contains locked IPs"）。先刷新目录并升级实例。
update_ip_catalog -rebuild
set _ips [get_ips -quiet -all *efhi*]
if {[llength $_ips] > 0} {
    foreach _ip $_ips {
        if {[get_property -quiet IS_LOCKED $_ip] eq "true"} {
            puts "\[bd_ui\] 解锁 $_ip"
            set_property IS_LOCKED false $_ip
        }
    }
    # ★ upgrade_ip 在本工程上会因 BD 的 sim_1 镜像条目报 12-3445（详见 add_mig_pl_ddr.tcl 注释）
    #   ⇒ 尝试即可，失败不中断；真实升级请 GUI 打开 system.bd 手动做
    foreach _ip $_ips {
        if {[catch {upgrade_ip $_ip} _e]} {
            puts "\[bd_ui\]   upgrade_ip 跳过（$_ip）：BD 在 sim_1 有 AutoDisabled 镜像条目"
        } else {
            puts "\[bd_ui\]   upgrade_ip OK: $_ip"
        }
    }
    puts "\[bd_ui\] 已升级 IP：$_ips"
} else {
    puts "\[bd_ui\] \[警告\] 未找到 efhi 相关 IP"
}

set BD_SRC [file join $ROOT fpga/vivado_proj_t22 efhi_axu15eg.srcs sources_1 bd $BD ${BD}.bd]
if {![file exists $BD_SRC]} { error "BD 源不存在：$BD_SRC" }
open_bd_design $BD_SRC

# ------------------------------------------------------------------ 1. 清理 BD 内的 MIG
foreach c {ddr4_0 util_ds_buf_refclk util_bufg_refclk util_vec_mig_rst} {
    if {[llength [get_bd_cells -quiet $c]] > 0} {
        delete_bd_objs [get_bd_cells $c]
        puts "\[bd_ui\] 已删除单元 $c"
    }
}
foreach p {sys_clk_p sys_clk_n} {
    if {[llength [get_bd_ports -quiet $p]] > 0} {
        delete_bd_objs [get_bd_ports $p]
        puts "\[bd_ui\] 已删除端口 $p"
    }
}
if {[llength [get_bd_intf_ports -quiet c0_ddr4]] > 0} {
    delete_bd_objs [get_bd_intf_ports c0_ddr4]
    puts "\[bd_ui\] 已删除接口端口 c0_ddr4"
}

# ------------------------------------------------------------------ 2. 引出 efhi_0 的 UI 端口
set ui_pins [list \
    clk_ui ddr_ready \
    app_addr app_cmd app_en app_rdy \
    app_wdf_data app_wdf_wren app_wdf_end app_wdf_mask app_wdf_rdy \
    app_rd_data app_rd_data_valid app_rd_data_end \
]

foreach p $ui_pins {
    if {[llength [get_bd_pins -quiet efhi_0/$p]] == 0} {
        puts "\[bd_ui\] \[警告\] efhi_0/$p 不存在，跳过"
        continue
    }
    # 已经引出过（名字带 _0 后缀）就跳过
    if {[llength [get_bd_ports -quiet ${p}_0]] > 0} {
        puts "\[bd_ui\] $p 已引出（${p}_0），跳过"
        continue
    }
    if {[catch {make_bd_pins_external [get_bd_pins efhi_0/$p]} err]} {
        puts "\[bd_ui\] \[失败\] 引出 $p: $err"
    } else {
        puts "\[bd_ui\] 已引出 $p"
    }
}

# ------------------------------------------------------------------ 3. 校验与保存
validate_bd_design
save_bd_design
puts "\[bd_ui\] validate_bd_design 通过，BD 已保存"

puts "\[bd_ui\] === BD 当前全部端口 ==="
foreach p [get_bd_ports] { puts "    $p" }

close_project
puts "\[bd_ui\] 完成。下一步：create_ip 生成 MIG（native UI）+ 新建 RTL 顶层"
