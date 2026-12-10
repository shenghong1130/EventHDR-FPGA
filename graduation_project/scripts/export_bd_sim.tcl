# ============================================================================
#  export_bd_sim.tcl -- export the REAL board BD (system.bd) for ModelSim
#
#  This is the ONLY correct way to simulate what actually runs on the board:
#    - DUT is system_wrapper (the real BD: PS + 2x SmartConnect + efhi_0)
#    - SmartConnect / PS VIP are OFFICIAL Xilinx models, not hand-written
#    - native UI (app_*) is exported to the top level exactly as on the board
#
#  Uses the pre-compiled Xilinx libs at D:/simlib/modelsim (compile_simlib).
# ============================================================================

set ROOT "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai"
set XPR  "$ROOT/fpga/vivado_proj_t22/efhi_axu15eg.xpr"
set BDF  "$ROOT/fpga/vivado_proj_t22/efhi_axu15eg.srcs/sources_1/bd/system/system.bd"
set OUT  "$ROOT/msim/bd_official"

file mkdir $OUT

puts "=== open project ==="
open_project $XPR

puts "=== set simulator = ModelSim ==="
set_property target_simulator ModelSim [current_project]
if {[file exists "D:/simlib/modelsim/modelsim.ini"]} {
    set_property compxlib.modelsim_compiled_library_dir {D:/simlib/modelsim} [current_project]
    puts "  compxlib dir = D:/simlib/modelsim"
}

puts "=== open BD ==="
open_bd_design $BDF

puts "=== BD cells ==="
foreach c [get_bd_cells -quiet] {
    puts "  [get_property NAME $c]  vlnv=[get_property -quiet VLNV $c]"
}

puts "=== export_simulation (modelsim, whole BD) ==="
# -of_objects 指向 BD：导出整个 BD 的仿真环境（含 wrapper / SmartConnect 网表 / PS VIP）
if {[catch {
    export_simulation -simulator modelsim \
        -of_objects [get_files $BDF] \
        -directory $OUT \
        -force
} e]} {
    puts "EXPORT-FAIL: $e"
    close_project
    exit 1
}
puts "EXPORT-OK"

puts "=== generated files ==="
foreach f [glob -nocomplain -directory $OUT *] {
    puts "  [file tail $f]  [file size $f] bytes"
}

close_project
exit 0
