# ============================================================================
#  run_xsim_board_smc.tcl —— 用 XSim 跑「带 SmartConnect」的 board TB
#
#  ★为什么必须用 XSim：
#    SmartConnect 的 sc_* 核心是 IEEE 1735 加密
#    （key_keyname = "MGC-VERIF-SIM-RSA-2"，Mentor/Questa 的 key）。
#    ModelSim SE 10.6d（2018.02）和 2020.4 都解不开 ⇒ vlog 报
#      Undefined variable: '<protected>'
#    XSim 有 Xilinx 自己的预编译库（data/xsim/ip/smartconnect_v1_0）⇒ 能跑。
#
#  ★与 tb_board_pl_xsim（3 个独立 axi_slv_ram，ModelSim 上 33 秒全量）的分工：
#    本脚本跑的那个保留 **SmartConnect 3 SI→1 MI 仲裁 + 256b→128b 窄化**覆盖；
#    ModelSim 那个放弃仲裁换速度。判据完全相同。
#
#  用法（Vivado Tcl Console 或 vivado -mode batch -source）：
#      cd D:/1.Project/3DGS/DVS_camera/efhi_opt_ai/fpga
#      vivado -mode batch -source run_xsim_board_smc.tcl
#
#  规模提示：XSim 速度约 0.56 us/s ⇒ 全量一窗（≈59 ms）要 29 小时。
#    本脚本默认只跑 300 us（约 9 分钟），用来验证：
#      T_CLEAR 进入/离开 + CLEAR_CYCLES > 0 + 事件读开始推进 + 无 SMC 挂死。
#    要跑全量请改用 tb_board_pl_xsim + ModelSim。
# ============================================================================

set ROOT [file normalize [file join [pwd] ..]]
set PROJ "$ROOT/fpga/vivado_proj_t22/efhi_axu15eg.xpr"

puts "=== open project: $PROJ ==="
open_project $PROJ

set tb_smc "$ROOT/rtl/tb/tb_board_pl_xsim_smc.sv"
if {![file exists $tb_smc]} { error "TB 不存在: $tb_smc" }

# 把 SMC 版加进 sim_1（若已加过则跳过）
set already [get_files -quiet -of_objects [get_filesets sim_1] $tb_smc]
if {$already eq ""} {
    puts "=== add_files: tb_board_pl_xsim_smc.sv ==="
    add_files -fileset sim_1 -norecurse $tb_smc
} else {
    puts "=== tb_board_pl_xsim_smc.sv 已在 sim_1 里 ==="
}

set_property include_dirs [list "$ROOT/rtl/rtl"] [get_filesets sim_1]
set_property top      tb_board_pl_xsim_smc [get_filesets sim_1]
set_property top_lib  xil_defaultlib        [get_filesets sim_1]
puts "=== sim_1 top = [get_property top [get_filesets sim_1]] ==="

puts "=== launch_simulation (behavioral) ==="
if {[catch {launch_simulation -mode behavioral} e]} {
    puts "LAUNCH-FAIL: $e"
    exit 1
}

# 与 ModelSim 版相同的 plusarg；CLR_KB=64 让清零只要 21.6us（全量 9.6MB 要 3.24ms）
set args [list \
    "+GOLDEN_DIR=$ROOT/out_golden" \
    "+LDR_FRAME=0000" \
    "+WIN_IDX=0" \
    "+CLR_KB=64" \
    "+VOXEL_CMP=0" \
]
puts "=== run with: $args ==="
catch {run -all } e2
puts "RUN-RESULT: $e2"

puts "=== 关键判据（从 XSim 日志看）==="
puts "  · PASS3 / CLEAR_CYCLES > 0        ⇒ T_CLEAR 通路正常"
puts "  · ACCEPTED 递增                    ⇒ 事件读在推进（SMC 未挂死）"
puts "  · [mem] 越界告警为 0               ⇒ amap 译码正确"
puts ""
puts "★注意：本 TB 走全量会很久（XSim 0.56 us/s）。"
puts "  要全量 golden 请用 ModelSim + tb_board_pl_xsim："
puts "    cd msim ; vsim -c -do run_board.do      # 约 33 秒"
