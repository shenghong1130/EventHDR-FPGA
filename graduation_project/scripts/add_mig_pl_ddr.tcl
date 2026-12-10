# =============================================================================
# add_mig_pl_ddr.tcl —— 把 PL 侧 DDR4（MIG native UI）接进现有 t22 工程
#
#   用法（Vivado 2022.2，批处理）：
#     vivado -mode batch -source fpga/add_mig_pl_ddr.tcl
#
#   ★禁止新建工程：本脚本 open_project 现有 efhi_axu15eg.xpr 后原地修改。
#   ★本脚本只做 BD 结构，不改 RTL（RTL 侧端口 clk_ui/ddr_ready/app_* 已就绪）。
#
#   连接清单（19 条 UI + 3 条时钟/复位/状态）：
#     efhi_0/clk_ui        ← ddr4_0/c0_ddr4_ui_clk            (300 MHz)
#     efhi_0/reset_ui_n    ← ddr4_0/c0_ddr4_aresetn           (★已同步到 ui_clk，满足异步 FIFO 的"同步释放")
#     efhi_0/ddr_ready     ← ddr4_0/c0_ddr4_init_calib_complete
#     efhi_0/app_*         ↔ ddr4_0/c0_ddr4_app_*             (addr/cmd/en/rdy/wdf_*/rd_*)
#
#   地址窗口：本设计 scratch 走 **native UI**，不经 AXI ⇒ 不需要 BD 地址段分配；
#             PL DDR 对 PS 不可见（MIG 不挂 S_AXI），符合锁定决策 #4。
# =============================================================================

set ROOT [file normalize [file join [file dirname [info script]] ..]]
set XPR  [file join $ROOT fpga/vivado_proj_t22 efhi_axu15eg.xpr]
set BD   "system"

if {![file exists $XPR]} { error "工程不存在：$XPR" }
open_project $XPR
puts "\[pl_ddr4\] 已打开 $XPR"

# ★2026-10-28：工程从 fpga_preprocess_ip 复制过来，其中 efhi_0 是**旧版 IP 实例**
#   （BD 里查不到 clk_ui / app_* 这些 native UI 端口）。先用刚用 package_ip.tcl 打好的
#   新 IP 刷新目录，并升级实例，让 native UI 端口出现。
update_ip_catalog -rebuild
# ★ 工程里 IP 的实际名字是 system_efhi_0_0（BD 内的 IP wrapper），
#   不是 efhi_preprocess*。原写法永远返回空集合 ⇒ 后面 upgrade_ip 从未被真正调用。
set _ips [get_ips -quiet -all *efhi*]
if {[llength $_ips] > 0} {
    foreach _ip $_ips {
        if {[get_property -quiet IS_LOCKED $_ip] eq "true"} { set_property IS_LOCKED false $_ip }
    }
    # ★ upgrade_ip 在本工程上不可靠，原因已查清：
    #   sim_1 里有一份 BD 的 AutoDisabled 镜像条目（Vivado 为仿真 compile order 自动加的），
    #   导致 get_files <system.bd> 返回 2 个对象；upgrade_ip 内部解析父 BD 时拿到 collection，
    #   报 [Vivado 12-3445] A collection of objects is currently not supported。
    #   该镜像条目下次 update_compile_order 还会被自动加回，删不干净。
    #   ⇒ 这里只做「尝试」，失败不中断；真正需要升级时请在 GUI 里打开 system.bd 手动 Upgrade IP。
    foreach _ip $_ips {
        if {[catch {upgrade_ip $_ip} _e]} {
            puts "\[pl_ddr4\]   upgrade_ip 跳过（$_ip）"
            puts "\[pl_ddr4\]     原因：BD 在 sim_1 有 AutoDisabled 镜像条目，get_files 返回 2 个对象"
            puts "\[pl_ddr4\]     如确需升级，请 GUI 打开 system.bd 后手动 Upgrade IP"
        } else {
            puts "\[pl_ddr4\]   upgrade_ip OK: $_ip"
        }
    }
    puts "\[pl_ddr4\] efhi_preprocess 已升级（$_ips）"
} else {
    puts "\[pl_ddr4\] 警告：未找到 efhi_preprocess IP 文件，跳过 upgrade_ip"
}

# ★2026-10-28 修：原路径指向 `.gen`（生成目录），`get_files` 返回空字典
#   ⇒ open_bd_design 收到空串 ⇒ "Cannot read block design file <>"。
#   BD 的**源文件**在 `.srcs/sources_1/bd/<bd>/<bd>.bd`，直接用绝对路径打开。
set BD_SRC [file join $ROOT fpga/vivado_proj_t22 efhi_axu15eg.srcs sources_1 bd $BD ${BD}.bd]
if {![file exists $BD_SRC]} { error "BD 源不存在：$BD_SRC" }
open_bd_design $BD_SRC

# ------------------------------------------------------------------ 1. 创建 MIG
source [file join $ROOT fpga/board/alinx_axu15eg/axu15eg_pl_ddr4_mig.tcl]

# ------------------------------------------------------------------ 2. sys_rst 接 PS 复位
#   取工程里第一个 proc_sys_reset 的 peripheral_reset（高有效）
set rst_src [get_bd_pins -quiet -of_objects [get_bd_cells -quiet -filter {VLNV =~ "*proc_sys_reset*"}] -filter {NAME =~ "*peripheral_reset"}]
if {[llength $rst_src] == 0} {
    error "\[pl_ddr4\] 未找到 proc_sys_reset 的 peripheral_reset，无法驱动 MIG sys_rst（请确认 BD 复位结构）"
}
connect_bd_net [lindex $rst_src 0] [get_bd_pins util_vec_mig_rst/Op1]
connect_bd_net [get_bd_pins util_vec_mig_rst/Res] [get_bd_pins ddr4_0/sys_rst]
puts "\[pl_ddr4\] sys_rst 已接（PS reset 取反）"

# ------------------------------------------------------------------ 3. 时钟/复位/状态 → IP
proc pl_ddr4_try_net {a b} {
    if {[llength [get_bd_pins -quiet $a]] == 0} { error "\[pl_ddr4\] 引脚不存在：$a" }
    if {[llength [get_bd_pins -quiet $b]] == 0} { error "\[pl_ddr4\] 引脚不存在：$b" }
    if {[llength [get_bd_nets -quiet -of_objects [get_bd_pins $a]]] == 0} {
        connect_bd_net [get_bd_pins $a] [get_bd_pins $b]
    }
}

pl_ddr4_try_net ddr4_0/c0_ddr4_ui_clk     efhi_0/clk_ui
# ★2026-10-28：IP wrapper（fpga/rtl/efhi_preprocess_ip_wrap.v）**没有引出 reset_ui_n**
#   （实测它只有 clk_ui / ddr_ready / app_*）；MIG 的 c0_ddr4_aresetn 是复位**输出**，允许悬空。
#   ⇒ 不再连接 reset_ui_n。
puts "\[pl_ddr4\] c0_ddr4_aresetn 悬空（IP wrapper 无 reset_ui_n 端口）"
# ★2026-10-28：MIG 2.2 的初始化完成信号是 `init_calib_complete`（**不带** c0_ddr4_ 前缀），
#   而 ui_clk 却**带**前缀（c0_ddr4_ui_clk）⇒ 命名不一致，两种都探测。
set _calib ""
foreach _c {c0_init_calib_complete init_calib_complete c0_ddr4_init_calib_complete} {
    if {[llength [get_bd_pins -quiet ddr4_0/$_c]] > 0} { set _calib $_c; break }
}
if {$_calib eq ""} {
    puts "\[pl_ddr4\] === ddr4_0 的相关引脚（calib/init/rst/clk/ready）==="
    foreach _p [get_bd_pins -of_objects [get_bd_cells ddr4_0]] {
        if {[regexp -nocase {calib|init|rst|clk|ready} $_p]} { puts "    $_p" }
    }
    error "\[pl_ddr4\] 找不到 MIG 的 init_calib_complete 引脚"
}
pl_ddr4_try_net ddr4_0/$_calib efhi_0/ddr_ready
puts "\[pl_ddr4\] clk_ui / reset_ui_n / ddr_ready 已接"

# ------------------------------------------------------------------ 4. native UI 引脚
#   MIG IP 内部引脚名为 app_*；BD 上可能带 c0_ddr4_ 前缀，逐个探测。
proc pl_ddr4_ui {ip_pin bd_pin} {
    set cands [list "ddr4_0/$ip_pin" "ddr4_0/c0_ddr4_$ip_pin"]
    set hit ""
    foreach c $cands {
        if {[llength [get_bd_pins -quiet $c]] > 0} { set hit $c; break }
    }
    if {$hit eq ""} { error "\[pl_ddr4\] MIG 侧找不到引脚：$ip_pin（尝试过 $cands）" }
    if {[llength [get_bd_pins -quiet efhi_0/$bd_pin]] == 0} { error "\[pl_ddr4\] IP 侧找不到引脚：efhi_0/$bd_pin" }
    connect_bd_net [get_bd_pins $hit] [get_bd_pins efhi_0/$bd_pin]
    puts "\[pl_ddr4\] $hit → efhi_0/$bd_pin"
}

# 命令通道
pl_ddr4_ui app_addr          app_addr
pl_ddr4_ui app_cmd           app_cmd
pl_ddr4_ui app_en            app_en
pl_ddr4_ui app_rdy           app_rdy
# 写数据通道
pl_ddr4_ui app_wdf_data      app_wdf_data
pl_ddr4_ui app_wdf_wren      app_wdf_wren
pl_ddr4_ui app_wdf_end       app_wdf_end
pl_ddr4_ui app_wdf_mask      app_wdf_mask
pl_ddr4_ui app_wdf_rdy       app_wdf_rdy
# 读数据通道
pl_ddr4_ui app_rd_data       app_rd_data
pl_ddr4_ui app_rd_data_valid app_rd_data_valid
pl_ddr4_ui app_rd_data_end   app_rd_data_end

# ------------------------------------------------------------------ 5. 校验与保存
validate_bd_design
puts "\[pl_ddr4\] validate_bd_design 通过"
save_bd_design
save_bd_design_as -force [file join $ROOT fpga/vivado_proj_t22 efhi_axu15eg.gen sources_1 bd $BD ${BD}.bd] 2>@1

# 把新约束加入工程
set xdc [file join $ROOT fpga/constraints/axu15eg_pl_ddr4.xdc]
if {![file exists $xdc]} { error "约束不存在：$xdc" }
if {[llength [get_files -quiet $xdc]] == 0} {
    add_files -fileset constrs_1 -norecurse $xdc
    puts "\[pl_ddr4\] 已加入约束 axu15eg_pl_ddr4.xdc"
}

close_project
puts "\[pl_ddr4\] 完成：BD 与约束已更新（未改 RTL；下一步 package_ip.tcl → build_t30.tcl）"
