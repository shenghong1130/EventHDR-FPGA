# ============================================================================
#  package_ip.tcl —— 把 RTL 打包成可进 block design 的 Vivado IP
#
#  用法（工程根目录）：
#     vivado -mode batch -source fpga/package_ip.tcl
#  产物：
#     fpga/ip_repo/efhi_preprocess_1.0/{component.xml, src/*, xgui/*}
#
#  设计点：
#    · IP 顶层用**纯 Verilog 壳** fpga/rtl/efhi_preprocess_ip_wrap.v
#      （Vivado IP Packager 对 SystemVerilog 顶层支持不完整：实测只解析出
#        clk/reset_n/irq 等 5 个端口，AXI 端口全丢 ⇒ BD 里没有接口）
#      壳里用 X_INTERFACE_INFO 显式声明：S_AXI(AXI4-Lite 4KB) / M_AXI(AXI4 256b) /
#      CLK / RST / IRQ；内部实例化 SystemVerilog 的 efhi_preprocess_top，逻辑零改动
#    · M_AXI_ID_WIDTH 默认 **6**，与 ZynqMP S_AXI_HP0 的 6bit ID 直配（RTL 里 ID 恒 0）
# ============================================================================
set script_dir [file normalize [file dirname [info script]]]
set root       [file normalize [file join $script_dir ..]]
set rtl_dir    [file join $root rtl rtl]
set wrap_dir   [file join $script_dir rtl]
set repo_dir   [file join $script_dir ip_repo]
set ip_name    efhi_preprocess
set ip_ver     1.0
set ip_dir     [file join $repo_dir ${ip_name}_${ip_ver}]
set part_name  xczu15eg-ffvb1156-2-i
set top_name   efhi_preprocess_ip_wrap

puts "=== package_ip: root=$root part=$part_name top=$top_name ==="

file mkdir $repo_dir
if {[file exists $ip_dir]} { file delete -force $ip_dir }

create_project -in_memory -part $part_name
set_property include_dirs [list $rtl_dir] [current_fileset]

# ---- DataMover 子 IP（MM2S only）：rtl 里 axi_datamover_mm2s 例化 axi_datamover_core ----
#   ★为什么必须在这里生成：top 的综合路径（`ifdef NATIVE_SIM 的 else 分支）例化了
#     axi_datamover_mm2s，它内部例化 axi_datamover_core。若不在 IP 目录里放这个 xci，
#     system_efhi_0_0 的 OOC 综合会报 module 'axi_datamover_core' not found。
set dm_dir [file join $ip_dir ip]
file mkdir $dm_dir
create_ip -name axi_datamover -vendor xilinx.com -library ip -version 5.1 \
    -module_name axi_datamover_core -dir $dm_dir
set_property -dict [list \
    CONFIG.c_include_mm2s {Full} \
    CONFIG.c_include_s2mm {Basic} \
    CONFIG.c_m_axi_mm2s_data_width {256} \
    CONFIG.c_m_axis_mm2s_tdata_width {256} \
    CONFIG.c_mm2s_burst_size {64} \
    CONFIG.c_mm2s_btt_used {16} \
    CONFIG.c_m_axi_mm2s_addr_width {32} \
    CONFIG.c_include_mm2s_dre {0} \
] [get_ips axi_datamover_core]
generate_target all [get_ips axi_datamover_core]
# ★把 xci 读进 current_fileset：这样后面 ipx::package_project -import_files
#   会把它作为 IP 的一个源文件带进 src/，BD 的 OOC 综合就能展开它
#   （比 ipx::add_subcore 更可靠——后者签名需要 file group，实测报
#    "Missing value for argument 'fileGroup_obj'"）。
read_ip [file join $dm_dir axi_datamover_core axi_datamover_core.xci]
puts "=== datamover sub-ip generated + read_ip at $dm_dir ==="

set sv_files [glob [file join $rtl_dir *.sv]]
puts "=== sources: [llength $sv_files] SV + [file tail [file join $wrap_dir $top_name.v]] ==="
read_verilog -sv $sv_files
read_verilog [file join $wrap_dir $top_name.v]

set_property top $top_name [current_fileset]
update_compile_order -fileset sources_1

# ---- 打包（-import_files 复制源文件，IP 自包含 ✓）---------------------------
ipx::package_project -root_dir $ip_dir -vendor user.org -library user \
    -taxonomy /UserIP -import_files -set_current true -force

set core [ipx::current_core]

# ---- 声明对 axi_datamover 的依赖（子核）------------------------------------
#   没有这一句，BD 里综合 system_efhi_0_0 时找不到 axi_datamover_core。
# ★Sub-Core Reference 必须加在 **file group** 上（不是 core 上）。
#   UG1119 "Add Sub-Core Reference"（GUI 里是 File Groups -> Synthesis 右键）
#   对应 Tcl 就是 ipx::add_subcore <vlnv> <fileGroup_obj>。
#   作用：父 IP 被 generate 时，Vivado 会把子 IP 的源文件一并复制到输出目录，
#   因此 OOC 综合 system_efhi_0_0 时 axi_datamover_core 可被解析。
#   file group 名字实测取自 component.xml：
#     xilinx_anylanguagesynthesis / xilinx_anylanguagebehavioralsimulation
foreach _fgn {xilinx_anylanguagesynthesis xilinx_anylanguagebehavioralsimulation} {
    set _fg ""
    catch { set _fg [ipx::get_file_groups $_fgn -of_objects $core] }
    if {$_fg eq ""} {
        puts "WARN: file group '$_fgn' not found, skip subcore"
    } elseif {[catch {ipx::add_subcore "xilinx.com:ip:axi_datamover:5.1" $_fg} _e]} {
        puts "WARN: add_subcore to $_fgn failed: $_e"
    } else {
        puts "=== subcore added to $_fgn: xilinx.com:ip:axi_datamover:5.1 ==="
    }
}

set_property vendor_display_name {EFHI Project} $core
set_property name $ip_name $core
set_property version $ip_ver $core
set_property display_name {EFHI-03 Preprocess (DVS+APS)} $core
set_property description {DVS 事件体素化/Q12 量化 + APS 4K->720P 3x3 resize 的 LDR 通路；AXI4 主口 256bit + AXI4-Lite 配置口} $core
set_property supported_families { zynquplus Production } $core

# ---- 顶层参数（BD 中可覆盖；默认=已验证配置）--------------------------------
proc ensure_user_param {name value} {
    set core [ipx::current_core]
    if {[llength [ipx::get_user_parameters $name -of_objects $core]] == 0} {
        set p [ipx::add_user_parameter $name $core]
    } else {
        set p [ipx::get_user_parameters $name -of_objects $core]
    }
    set_property value_resolve_type user $p
    set_property value $value $p
    set_property display_name $name $p
    return $p
}
ensure_user_param NUM_ENGINES        4
ensure_user_param C_S_AXI_ADDR_WIDTH 12
ensure_user_param M_AXI_ADDR_WIDTH   64
ensure_user_param M_AXI_DATA_WIDTH   256
ensure_user_param M_AXI_ID_WIDTH     6

ipx::create_xgui_files $core
ipx::update_checksums $core
ipx::save_core $core

# ---- 自检：必须解析出 S_AXI / M_AXI / CLK / RST / IRQ ------------------------
set names {}
foreach intf [ipx::get_bus_interfaces -of_objects $core] {
    lappend names [get_property name $intf]
    puts [format "=== bus interface: %-8s abst=%s" \
        [get_property name $intf] [get_property -quiet abstraction_type.vlnv $intf]]
}
foreach need {S_AXI M_AXI M_AXI_EV M_AXI_APS} {
    if {[lsearch -exact $names $need] < 0} {
        error "打包自检失败：缺少总线接口 $need（实际：$names）"
    }
}
set mmaps [ipx::get_memory_maps -of_objects $core]
puts "=== memory maps: $mmaps ==="
foreach mm $mmaps {
    foreach blk [ipx::get_address_blocks -of_objects $mm] {
        puts [format "=== addr block: %s range=%s" [get_property name $blk] [get_property range $blk]]
    }
}
close_project
puts "=== DONE: $ip_dir ==="
