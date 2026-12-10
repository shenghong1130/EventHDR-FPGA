# =============================================================================
# create_mig_ip.tcl —— WP5 第 3 步：在**工程内**用 create_ip 生成 MIG（native UI）
#
#   ★为什么不用 BD：BD 里 MIG 的 C0.DDR4_AxiSelection 是 disabled parameter，
#     被强制 true ⇒ 只出 c0_ddr4_s_axi_*，没有 app_*。而 create_ip 时该参数
#     默认 false（已实测），可以正常得到 native UI。
#
#   参数全部来自官方 ALINX AXU15EG 的 pl_config.tcl（逐条核实）：
#     DataWidth 32 / MemoryPart MT40A512M16HA-083E / TimePeriod 833 ps (DDR4-2400)
#     InputClockPeriod 4998 ps (200 MHz) / CLKFBOUT_MULT 15 / DIVCLK_DIVIDE 2
#     CLKOUT0_DIVIDE 5  ⇒ VCO=1500MHz, PHY=ui_clk=300MHz
#     CasLatency 17 / CasWriteLatency 12
# =============================================================================

set ROOT [file normalize [file join [file dirname [info script]] ..]]
set XPR  [file join $ROOT fpga/vivado_proj_t22 efhi_axu15eg.xpr]
set IPDIR [file join $ROOT fpga/vivado_proj_t22 efhi_axu15eg.srcs sources_1 ip]

if {![file exists $XPR]} { error "工程不存在：$XPR" }
open_project $XPR
puts "\[mig_ip\] 已打开 $XPR"

# ------------------------------------------------------------------ 1. 生成 / 复用 IP
#  ★★2026-10-31：默认**强制重建**。
#    原因：旧 ddr4_0 的参数不全（缺 PhyClockRatio / DataMask / BurstLength /
#    Mem_Add_Map，且 CasLatency=17 应为 18），导致 opt_design 报
#      ERROR: [Mig 66-99] Memory port c0_ddr4_dq[0] is not aligned with its
#             reference port c0_ddr4_dqs_c[0] ... Byte 3 of I/O Bank 65
#      ERROR: [Mig 66-99] Only N1 and N12 Sites are valid for allocating Address ports
#      ERROR: [Opt 31-306] MIG/Advanced IO Wizard Cores generation Failed
#    ⇒ MIG 的 byte group / 地址映射假设与板子 pinout 不符。
#    参数补齐后必须让 MIG **重新生成物理层**，不能复用旧 ddr4_0 的 dcp。
#    用 -KeepIp 1 可跳过删除（仅调试用）。
if {![info exists KeepIp]} { set KeepIp 0 }
if {$KeepIp == 0 && [llength [get_ips -quiet ddr4_0]] > 0} {
    puts "\[mig_ip\] 删除旧 ddr4_0（强制重新生成物理层）"
    catch {remove_files [get_files -quiet ddr4_0.xci]}
    catch {file delete -force [file join $IPDIR ddr4_0]}
}
if {[llength [get_ips -quiet ddr4_0]] > 0} {
    puts "\[mig_ip\] ddr4_0 已存在，直接复用（KeepIp=1）"
    set ip [get_ips ddr4_0]
} else {
    if {![file exists $IPDIR]} { file mkdir $IPDIR }
    create_ip -name ddr4 -vendor xilinx.com -library ip -version 2.2 \
              -module_name ddr4_0 -dir $IPDIR
    set ip [get_ips ddr4_0]
    puts "\[mig_ip\] create_ip 完成，默认 AxiSelection = [get_property CONFIG.C0.DDR4_AxiSelection $ip]"
}

# ------------------------------------------------------------------ 2. 参数（native UI）
#
#  ★★2026-10-31 重写：以「已实测跑通的 pl_ddr_ui_test 工程」为准，不在原 9 项基础上
#    继续猜。差异清单（原 → 新）：
#      CasLatency      17 → 18                （-083E @ DDR4-2400 的正确 CL）
#      DataMask        未设 → DM_NO_DBI        （★决定端口名是 dm_dbi_n 而非 dm_n）
#      PhyClockRatio   未设 → 4:1              （★ui_clk = 300 MHz，原值不确定）
#      BurstLength     未设 → 8                （影响 byte group / pin 交换规则）
#      Mem_Add_Map     未设 → ROW_COLUMN_BANK  （★正是 adr[0] 报错的根因）
#      CLKFBOUT_MULT 15 / DIVCLK_DIVIDE 2 / BANK_GROUP_WIDTH 1 → 不设（让 MIG 自动推导）
#      CLKOUT0_DIVIDE 5 → 保留（官方也设）
#
#    顺序也按官方：先给速率（TimePeriod/InputClockPeriod），再选颗粒（MemoryPart），
#    因为 MemoryPart 的合法性依赖当前 TimePeriod。
set_property -dict [list \
    CONFIG.C0.DDR4_TimePeriod        {833}                 \
    CONFIG.C0.DDR4_InputClockPeriod  {4998}                \
    CONFIG.C0.DDR4_MemoryType        {Components}          \
    CONFIG.C0.DDR4_MemoryPart        {MT40A512M16HA-083E}  \
    CONFIG.C0.DDR4_DataWidth         {32}                  \
    CONFIG.C0.DDR4_CasLatency        {18}                  \
    CONFIG.C0.DDR4_CasWriteLatency   {12}                  \
    CONFIG.C0.DDR4_DataMask          {DM_NO_DBI}           \
    CONFIG.C0.DDR4_PhyClockRatio     {4:1}                 \
    CONFIG.C0.DDR4_BurstLength       {8}                   \
    CONFIG.C0.DDR4_Mem_Add_Map       {ROW_COLUMN_BANK}     \
    CONFIG.C0.DDR4_CLKOUT0_DIVIDE    {5}                   \
    CONFIG.System_Clock              {No_Buffer}           \
    CONFIG.C0.DDR4_AxiSelection      {false}               \
] $ip

puts "\[mig_ip\] 参数设置后 AxiSelection = [get_property CONFIG.C0.DDR4_AxiSelection $ip]"
puts "\[mig_ip\] MemoryPart   = [get_property CONFIG.C0.DDR4_MemoryPart $ip]"
puts "\[mig_ip\] DataWidth    = [get_property CONFIG.C0.DDR4_DataWidth $ip]"
puts "\[mig_ip\] TimePeriod   = [get_property CONFIG.C0.DDR4_TimePeriod $ip]"

if {[get_property CONFIG.C0.DDR4_AxiSelection $ip] ne "false"} {
    error "\[mig_ip\] AxiSelection 仍为 true ⇒ 得不到 native UI，中止"
}

# ------------------------------------------------------------------ 2b. 参数核对表
#  逐项读回并与「已实测跑通的 pl_ddr_ui_test 工程」对比，任一项不符即 FAIL。
#  为什么必须做：上一轮的缺陷就是「写了参数但没核对生效值」——
#  CasLatency 写成 17（应 18）、DataMask/PhyClockRatio/BurstLength/Mem_Add_Map
#  根本没写，直到 opt_design 才以 MIG 66-99 的形式爆出来，白跑 5 轮综合。
puts "\[mig_ip\] === 参数核对表（对照 pl_ddr_ui_test 已验证值）==="
set expect {
    C0.DDR4_TimePeriod        833
    C0.DDR4_InputClockPeriod  4998
    C0.DDR4_MemoryType        Components
    C0.DDR4_MemoryPart        MT40A512M16HA-083E
    C0.DDR4_DataWidth         32
    C0.DDR4_CasLatency        18
    C0.DDR4_CasWriteLatency   12
    C0.DDR4_DataMask          DM_NO_DBI
    C0.DDR4_PhyClockRatio     4:1
    C0.DDR4_BurstLength       8
    C0.DDR4_Mem_Add_Map       ROW_COLUMN_BANK
    C0.DDR4_CLKOUT0_DIVIDE    5
    C0.DDR4_AxiSelection      false
}
set nfail 0
foreach {k v} $expect {
    set got [get_property -quiet CONFIG.$k $ip]
    if {$got eq $v} {
        puts [format "  PASS  %-28s = %s" $k $got]
    } else {
        puts [format "  FAIL  %-28s = %s   (期望 %s)" $k $got $v]
        incr nfail
    }
}
if {$nfail > 0} {
    error "\[mig_ip\] 参数核对 $nfail 项不符 ⇒ 中止（不要带着错参数去综合）"
}
puts "\[mig_ip\] 参数核对全部 PASS"

# ------------------------------------------------------------------ 3. 生成综合产物
generate_target {instantiation_template synthesis} [get_files ddr4_0.xci]
puts "\[mig_ip\] generate_target 完成"

# ------------------------------------------------------------------ 4. 核对 native UI 端口是否齐全
set veo [file join $IPDIR ddr4_0 ddr4_0.veo]
if {[file exists $veo]} {
    puts "\[mig_ip\] === 例化模板里的 app_* / ui_clk 端口 ==="
    set fh [open $veo r]
    while {[gets $fh line] >= 0} {
        if {[regexp {app_|ui_clk|init_calib|sys_rst|c0_ddr4} $line]} {
            puts "    [string trim $line]"
        }
    }
    close $fh
} else {
    puts "\[mig_ip\] \[警告\] 未找到 $veo，无法核对端口"
}

# ★Vivado 2022.2：`save_project` 不存在；`save_project_as` 到**当前已打开路径**会报
#   "Project ... is already open"。而 `close_project` 默认就是保存（另有 -no_save 才不存），
#   ⇒ 直接 close_project 即可。
puts "\[mig_ip\] 关闭工程（close_project 默认保存）"
close_project
puts "\[mig_ip\] 完成。下一步：写 RTL 顶层 efhi_axu15eg_top.v 例化 system_wrapper + ddr4_0"
