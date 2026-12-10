# =============================================================================
# gen_bd_wrapper.tcl —— WP5 第 4 步：生成 BD 的 OOC 产物与顶层 wrapper
#
#   make_wrapper -top -import 会生成并导入 system_wrapper.v（BD 的实例化壳），
#   本脚本随后打印它的端口清单，供手工 RTL 顶层 efhi_axu15eg_top.v 对接。
# =============================================================================

set ROOT [file normalize [file join [file dirname [info script]] ..]]
set XPR  [file join $ROOT fpga/vivado_proj_t22 efhi_axu15eg.xpr]

if {![file exists $XPR]} { error "工程不存在：$XPR" }
open_project $XPR
puts "\[wrap\] 已打开 $XPR"

# ------------------------------------------------------------------ 1. 生成 BD 产物
generate_target all [get_files system.bd]
puts "\[wrap\] generate_target all 完成"

# ------------------------------------------------------------------ 2. 生成 wrapper 并导入
if {[llength [get_files -quiet *system_wrapper.v]] == 0} {
    set w [make_wrapper -files [get_files system.bd] -top -import]
    puts "\[wrap\] make_wrapper 返回：$w"
} else {
    puts "\[wrap\] system_wrapper.v 已存在"
}

update_compile_order -fileset sources_1

# ------------------------------------------------------------------ 3. 打印 wrapper 端口
set wfile ""
foreach f [get_files -quiet *system_wrapper.v] { set wfile [get_property FILE_NAME $f] }
if {$wfile eq ""} {
    # 退回到 .gen 下的路径
    set wfile [file join $ROOT fpga/vivado_proj_t22 efhi_axu15eg.gen sources_1 bd system hdl system_wrapper.v]
}
puts "\[wrap\] wrapper 文件：$wfile"

if {[file exists $wfile]} {
    puts "\[wrap\] === system_wrapper 端口清单 ==="
    set fh [open $wfile r]
    set in_port 0
    while {[gets $fh line] >= 0} {
        if {[regexp {^\s*(input|output|inout)\s} $line]} {
            puts "    [string trim $line]"
            set in_port 1
        } elseif {$in_port && [regexp {^\s*\);} $line]} {
            break
        }
    }
    close $fh
} else {
    puts "\[wrap\] \[错误\] 找不到 wrapper 文件"
}

# ------------------------------------------------------------------ 4. 打印 BD 顶层接口/端口
puts "\[wrap\] === BD 顶层端口 ==="
foreach p [get_bd_ports] {
    set d [get_property -quiet DIR $p]
    set l [get_property -quiet LEFT $p]
    set r [get_property -quiet RIGHT $p]
    if {$l ne "" && $l != $r} {
        puts "    $p  \[$l:$r\]  $d"
    } else {
        puts "    $p  $d"
    }
}
puts "\[wrap\] === BD 顶层接口端口 ==="
foreach ip [get_bd_intf_ports] { puts "    $ip" }

close_project
puts "\[wrap\] 完成"
