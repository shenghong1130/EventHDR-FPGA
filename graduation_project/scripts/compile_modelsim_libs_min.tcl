# ============================================================================
#  compile_modelsim_libs_min.tcl —— ModelSim 仿真库**最小集**
#
#  用法：
#    vivado -mode batch -source fpga/compile_modelsim_libs_min.tcl
#
#  ★为什么用最小集：
#    -library all 会把 Vivado 自带的几十个 IP 库全编一遍
#    （ai_pl / ai_ei / 各种 *_vip / smartconnect / datamover ...），
#    耗时 1-2 小时，而本项目根本用不到其中绝大多数。
#
#  ★最小集 = unisim [+ simprim]：
#    unisim   -> ModelSim 库 unisims_ver（原语门级模型，必需）
#               同时会输出 secureip（加密 IP 黑盒 + glbl）
#    simprim  -> ModelSim 库 simprims_ver（时序仿真用，本轮可暂不编）
#
#  ★验证方式：日志里必须同时出现
#      Compiling verilog library 'secureip'
#      Compiling verilog library 'unisims_ver'
#    两者齐了才说明够用（SmartConnect 网表需要 unisims_ver + secureip + xpm）。
#    若缺 xpm，再单独补编（见文件末尾注释）。
# ============================================================================

set out_dir "D:/simlib/modelsim"

puts "=== compile_simlib (MIN) -> $out_dir ==="
puts "=== family: zynquplus, library: unisim ==="

file mkdir $out_dir

set _t0 [clock seconds]

if {[catch {
    compile_simlib \
        -simulator modelsim \
        -family zynquplus \
        -language all \
        -library unisim \
        -dir $out_dir \
        -force
} _err]} {
    puts "COMPILE-FAIL: $_err"
    exit 1
}

set _dt [expr {[clock seconds] - $_t0}]
puts "COMPILE-OK  elapsed=${_dt}s"

# ---- 产物自检：核心库必须齐全 ---------------------------------------------
puts "=== 产物检查（ModelSim 逻辑库名）==="
set _missing {}
foreach _d {unisims_ver secureip} {
    set _p [file join $out_dir $_d]
    if {[file exists $_p]} {
        set _n [llength [glob -nocomplain [file join $_p *]]]
        puts "  OK   $_d  ($_n entries)"
    } else {
        puts "  MISS $_d"
        lappend _missing $_d
    }
}
# xpm 不一定随 unisim 出来，单独检查但不报错
set _px [file join $out_dir xpm]
if {[file exists $_px]} {
    puts "  OK   xpm"
} else {
    puts "  NOTE xpm 未生成（若仿真报 xpm_* 未定义，需单独补编）"
}

set _ini [file join $out_dir modelsim.ini]
if {[file exists $_ini]} {
    puts "  OK   modelsim.ini -> $_ini"
} else {
    puts "  MISS modelsim.ini"
}

if {[llength $_missing] > 0} {
    puts "=== 警告：缺库 $_missing ==="
}
puts "=== DONE ==="

# ---------------------------------------------------------------------------
# 如果后面需要补 simprim（时序仿真）或 xpm，另开一次不要 -force：
#   compile_simlib -simulator modelsim -family zynquplus -language all \
#       -library simprim -dir $out_dir
# ---------------------------------------------------------------------------
