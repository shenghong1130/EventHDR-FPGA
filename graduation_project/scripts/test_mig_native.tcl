# =============================================================================
# test_mig_native.tcl —— 验证：**BD 之外**用 create_ip 生成 MIG 时，
#   C0.DDR4_AxiSelection 能否设成 false（native UI / app_* 接口）。
#
#   背景：在 Block Design 里 set_property CONFIG.C0.DDR4_AxiSelection false
#         会报 "disabled parameter ... ignored"，MIG 被强制成 AXI 模式，
#         引脚只有 c0_ddr4_s_axi_*，没有 app_addr/app_en/app_rdy。
#   本脚本用 -in_memory 工程（不落盘）快速判别。
# =============================================================================
set part_name "xczu15eg-ffvb1156-2-e"

create_project -in_memory -part $part_name

# ---- 1) 立即设 AxiSelection（在其它参数之前）
create_ip -name ddr4 -vendor xilinx.com -library ip -version 2.2 -module_name ddr4_0
set ip [get_ips ddr4_0]
puts "=== 创建后默认 AxiSelection = [get_property CONFIG.C0.DDR4_AxiSelection $ip]"

set_property -dict [list \
    CONFIG.C0.DDR4_AxiSelection     {false}               \
    CONFIG.C0.DDR4_DataWidth        {32}                  \
    CONFIG.C0.DDR4_MemoryPart       {MT40A512M16HA-083E}  \
    CONFIG.C0.DDR4_TimePeriod       {833}                 \
    CONFIG.C0.DDR4_InputClockPeriod {4998}                \
    CONFIG.C0.DDR4_CasLatency       {17}                  \
    CONFIG.C0.DDR4_CasWriteLatency  {12}                  \
    CONFIG.C0.DDR4_CLKFBOUT_MULT    {15}                  \
    CONFIG.C0.DDR4_DIVCLK_DIVIDE    {2}                   \
    CONFIG.C0.DDR4_CLKOUT0_DIVIDE   {5}                   \
    CONFIG.C0.DDR4_MemoryType       {Components}          \
    CONFIG.System_Clock             {No_Buffer}           \
] $ip
puts "=== 设置后 AxiSelection = [get_property CONFIG.C0.DDR4_AxiSelection $ip]"

# ---- 2) 检查是否有 native UI 端口定义（在 IP 的 component.xml / 端口列表里）
update_compile_order -fileset sources_1
set fil [get_files -quiet */ddr4_0.xci]
puts "=== xci = $fil"

# ---- 3) 关键判据：综合出的 IP 是否有 app_addr 这类端口
#   用 report_property 看 IP 的端口不可行，改用 generate_target 后读 xci 的端口
if {$fil ne ""} {
    set ipdef [get_property IPDEF $fil]
    puts "=== IPDEF = $ipdef"
}

# 直接列出 IP 的引脚（通过 ipx）
if {[catch {
    ipx::open_ipxact_file [file join [get_property IP_DIR $fil] component.xml] -quiet
    set core [ipx::current_core]
    set ports [ipx::get_ports -of_objects $core]
    set app_ports {}
    foreach p $ports {
        set n [get_property name $p]
        if {[string match "app_*" $n]} { lappend app_ports $n }
    }
    puts "=== IP 定义里的 app_* 端口数 = [llength $app_ports]"
    if {[llength $app_ports] > 0} { puts "    样例: [lrange $app_ports 0 5]" }
    ipx::close_ipxact_file
} err]} {
    puts "=== 读 component.xml 失败(可忽略): $err"
}

puts "=== 结论：AxiSelection 最终 = [get_property CONFIG.C0.DDR4_AxiSelection $ip]"
puts "=== 若为 false ⇒ BD 外可以建 native UI；若为 true ⇒ IP 版本限制，需换方案"
