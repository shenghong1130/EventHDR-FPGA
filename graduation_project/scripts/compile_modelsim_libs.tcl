# ============================================================================
#  compile_modelsim_libs.tcl —— 为 ModelSim 编译 Xilinx 仿真库（修正版）
#
#  用法：
#    vivado -mode batch -source fpga/compile_modelsim_libs.tcl
#
#  ★关键：compile_simlib 的 -library 只接受 unisim / simprim / all。
#    'unisims_ver' 是**编译后**在 ModelSim 里的逻辑库名，不是这里的参数值。
#    -library all 会一次编完：
#        unisim      -> ModelSim 库名 unisims_ver（原语门级模型）
#        simprim     -> simprims_ver
#        secureip    -> secureip（MIG/GTH 等加密黑盒 + glbl）
#        xpm         -> xpm（XPM 宏）
#        + 所有 Vivado 自带 IP 的仿真库（axi_vip / smartconnect / datamover ...）
#
#  ★只编 zynquplus 家族：本板 XCZU15EG，其他家族不需要，省 70% 时间。
#    要覆盖全部器件就改成 -family all。
#
#  产出：
#    D:/simlib/modelsim/                库源码 + 编译产物
#    D:/simlib/modelsim/modelsim.ini    需 include 到 ModelSim 的 modelsim.ini
# ============================================================================

set out_dir "D:/simlib/modelsim"

puts "=== compile_simlib -> $out_dir ==="
puts "=== family: zynquplus (XCZU15EG), library: all ==="

file mkdir $out_dir

set _t0 [clock seconds]

if {[catch {
    compile_simlib \
        -simulator modelsim \
        -family zynquplus \
        -language all \
        -library all \
        -dir $out_dir \
        -force
} _err]} {
    puts "COMPILE-FAIL: $_err"
    exit 1
}

set _dt [expr {[clock seconds] - $_t0}]
puts "COMPILE-OK  elapsed=${_dt}s"

# ---- 结果自检 ---------------------------------------------------------------
puts "=== 产物检查（ModelSim 逻辑库名）==="
foreach _d {unisims_ver simprims_ver secureip xpm} {
    set _p [file join $out_dir $_d]
    if {[file exists $_p]} {
        set _n [llength [glob -nocomplain [file join $_p *]]]
        puts "  OK   $_d  ($_n entries)"
    } else {
        puts "  MISS $_d"
    }
}

set _ini [file join $out_dir modelsim.ini]
if {[file exists $_ini]} {
    puts "  OK   modelsim.ini -> $_ini"
    # 打印前几行 library 映射，便于核对
    set _f [open $_ini r]
    set _n 0
    while {[gets $_f _line] >= 0 && $_n < 12} {
        if {[string match "*_ver*" $_line] || [string match "*secureip*" $_line] || [string match "*xpm*" $_line]} {
            puts "        $_line"
            incr _n
        }
    }
    close $_f
} else {
    puts "  MISS modelsim.ini"
}

puts "=== DONE ==="
