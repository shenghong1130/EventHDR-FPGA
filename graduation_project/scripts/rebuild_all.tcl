# ============================================================================
#  rebuild_all.tcl —— 从 IP 源码到 bit 的完整重建（含 OOC run 重置）
#
#  用法：
#    vivado -mode batch -source fpga/rebuild_all.tcl
#
#  ★为什么必须有这个脚本（踩过的坑）：
#    1) `reset_run synth_1` **不会**级联重置 OOC 子 run
#       （system_efhi_0_0_synth_1）。不显式 reset 它，综合会直接复用
#       旧的 .dcp（10-29 17:18 的产物），RTL 改了等于没改。
#    2) `upgrade_ip` 在含多个 sub-design 的 BD 上会报
#       "A collection of objects is currently not supported"。
#       本脚本捕获该错误后，退化为**直接覆盖 ipshared/<hash>/src**，
#       并只 reset OOC + 顶层 run 来强制重编译。
# ============================================================================

set ROOT "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai"
set XPR  "$ROOT/fpga/vivado_proj_t22/efhi_axu15eg.xpr"
set BDF  "$ROOT/fpga/vivado_proj_t22/efhi_axu15eg.srcs/sources_1/bd/system/system.bd"
set IPSRC "$ROOT/fpga/ip_repo/efhi_preprocess_1.0/src"

puts "=== STEP 0: open project ==="
open_project $XPR
puts "  project: [get_property NAME [current_project]]"

puts "=== STEP 1: refresh IP catalog ==="
if {[catch {update_ip_catalog -rebuild} e]} { puts "  catalog warn: $e" } else { puts "  catalog rebuilt" }

puts "=== STEP 2: open BD and inspect efhi IP status ==="
open_bd_design $BDF
set efhi_ips [get_ips -quiet system_efhi_0_0]
foreach ip $efhi_ips {
    puts "  ip=$ip  status=[get_property -quiet IP_STATUS $ip]  ver=[get_property -quiet IP_VERSION $ip]"
}

puts "=== STEP 3: try upgrade_ip (may fail on multi-subdesign BD) ==="
set upgrade_ok 0
foreach ip $efhi_ips {
    if {[catch {upgrade_ip $ip} e]} {
        puts "  upgrade_ip FAILED: $e"
    } else {
        puts "  upgrade_ip OK: $ip"
        set upgrade_ok 1
    }
}

puts "=== STEP 4: ensure ipshared src matches ip_repo src ==="
# ipshared 的目录名是内容 hash，会变；用 glob 找所有含 efhi_preprocess_top.sv 的
set ipshared_root "$ROOT/fpga/vivado_proj_t22/efhi_axu15eg.gen/sources_1/bd/system/ipshared"
set src_files [glob -nocomplain -directory $IPSRC *]
puts "  ip_repo src files: [llength $src_files]"

foreach d [glob -nocomplain -directory $ipshared_root *] {
    set tgt_top [file join $d src efhi_preprocess_top.sv]
    if {![file exists $tgt_top]} { continue }
    puts "  found ipshared: [file tail $d]"
    foreach f $src_files {
        file copy -force $f [file join $d src [file tail $f]]
    }
    # 验证关键改动已就位
    set fh [open $tgt_top r]; set body [read $fh]; close $fh
    set n_ddrready [regexp -all {ddr_ready_r} $body]
    puts "    ddr_ready_r occurrences: $n_ddrready"
    # 验证 SCRATCH_NATIVE=0
    set wrap [file join $d src efhi_preprocess_ip_wrap.v]
    if {[file exists $wrap]} {
        set fh [open $wrap r]; set wbody [read $fh]; close $fh
        if {[regexp {SCRATCH_NATIVE\s*=\s*1'b0} $wbody]} {
            puts "    SCRATCH_NATIVE = 1'b0  OK"
        } else {
            puts "    SCRATCH_NATIVE = 0 NOT FOUND  <-- PROBLEM"
        }
    }
    puts "    src updated"
}

puts "=== STEP 5: reset OOC + top runs (CRITICAL) ==="
#  ★2026-10-31：把 BD 的另外两个 OOC 子 run 也纳入 reset
#    现象：跑到 STEP 6 时 system_rst_ps_0_synth_1 / system_zynq_ultra_ps_e_0_0_synth_1 失败，
#      报 "ERROR: [Coretcl 2-155] Invalid project file name 'Vivado'"。
#    根因：这两个 run 的 runme.sh 是**旧环境**生成的，且命令被截断：
#      EAStep vivado -log  -m64 -product Vivado -mode batch -messageDb vivado.pb -notrace -source
#                    ↑ 缺日志名                                    ↑ 缺 -source 脚本路径
#      ⇒ Vivado 把 `-product` 的值 "Vivado" 当成 .xpr 文件名。
#    它们原本不在 reset 列表里 ⇒ 一直复用旧脚本。加进来强制重新生成。
#    （这两者的源是 PS IP 与复位 IP，RTL 没变，reset 只影响脚本生成，不影响功能。）
foreach r {system_efhi_0_0_synth_1 system_axi_smc_data_0_synth_1 \
           system_rst_ps_0_synth_1 system_zynq_ultra_ps_e_0_0_synth_1 \
           synth_1 impl_1} {
    if {[llength [get_runs -quiet $r]] > 0} {
        if {[catch {reset_run $r} e]} { puts "  reset $r warn: $e" } else { puts "  reset $r OK" }
    } else {
        puts "  run $r not found, skip"
    }
}

#  ★★2026-10-31（必须）：STEP 2 的 open_bd_design 会把顶层重置回 system_wrapper
#    实测证据（第 3 次 rebuild）：
#      xpr 里 TopModule = "system_wrapper"
#      synth_1/runme.log: synth_design -top system_wrapper
#    后果：system_wrapper 的 app_addr_0/app_en_0 等 BD 引出端口没有落点
#      （它们本该由 efhi_axu15eg_top 接到 ddr4_0 的 native UI）
#      ⇒ 悬空 ⇒ 被提升为顶层 OBUFF ⇒ "584 I/O ports" ⇒ IO Placement overutilization
#      ⇒ Placer could not place all instances（place_design 40% 处失败）。
#
#    所以每次 launch_runs 之前必须重新指定顶层。
#    （fpga/set_top.tcl 做的事，放在这里保证顺序正确。）
puts "=== STEP 5b: force top = efhi_axu15eg_top ==="
set TOPV [file join $ROOT fpga/rtl efhi_axu15eg_top.v]
set WRAPV [file join $ROOT fpga/vivado_proj_t22 efhi_axu15eg.gen/sources_1/bd/system/hdl/system_wrapper.v]

#  ★★2026-10-31（三处都必须，缺一不可）
#    第 5 次实测的 CRITICAL WARNING 把原因说得很清楚：
#      [filemgmt 20-742] The top module "efhi_axu15eg_top" ... can not be validated.
#      The current project is using automatic hierarchy update mode, and hence a new
#      suitable replacement top will be automatically selected.
#      Resolution: set_property source_mgmt_mode None [current_project]
#    以及 xpr 事实：efhi_axu15eg_top.v 只在 sim_smc fileset（L555），**不在 sources_1**
#      ⇒ 所以 set_property top 在 sources_1 上无效，综合仍 synth_design -top system_wrapper。
#
#    修法：
#      ① 关掉自动层次更新（否则 top 被自动替换）
#      ② 把 efhi_axu15eg_top.v / system_wrapper.v 显式加进 sources_1
#      ③ 再设 top + 整理编译顺序
puts "  switch source_mgmt_mode -> None (manual)"
if {[catch {set_property source_mgmt_mode None [current_project]} e]} {
    puts "  source_mgmt_mode warn: $e"
}
# ② 显式加入 sources_1（-fileset 不能省；不加就只在别的 fileset 里）
catch {add_files -fileset sources_1 -norecurse $WRAPV}
catch {add_files -fileset sources_1 -norecurse $TOPV}
puts "  files in sources_1: [llength [get_files -of_objects [get_filesets sources_1]]]"
# ③ 设 top
if {[catch {set_property top efhi_axu15eg_top [get_filesets sources_1]} e]} {
    puts "  set top warn: $e"
}
catch {update_compile_order -fileset sources_1}
set top_now [get_property top [get_filesets sources_1]]
puts "  TopModule = $top_now"
if {$top_now ne "efhi_axu15eg_top"} {
    puts "TOPSET-FAIL: 顶层=$top_now，终止（避免空跑综合+实现）"
    exit 1
}

#  关闭增量综合：否则 synth_1 会 read_checkpoint 复用一个旧 dcp，
#  RTL 改了等于没改（同一类坑：OOC 复用）。
if {[llength [get_runs -quiet synth_1]] > 0} {
    if {[catch {set_property AUTO_INCREMENTAL_CHECKPOINT 0 [get_runs synth_1]} e]} {
        puts "  disable incremental warn: $e"
    } else {
        puts "  AUTO_INCREMENTAL_CHECKPOINT = 0 on synth_1"
    }
}

puts "=== STEP 6: launch synthesis ==="
launch_runs synth_1 -jobs 8
wait_on_run synth_1
set st [get_property STATUS [get_runs synth_1]]
set prog [get_property PROGRESS [get_runs synth_1]]
puts "  synth_1: status=$st progress=$prog"
if {$prog ne "100%"} {
    puts "SYNTH-FAIL"
    exit 1
}
puts "SYNTH-OK"

puts "=== STEP 7: launch implementation to bitstream ==="
# ??178?2026-11-02??????????? hold ???????overlaps 9?1455??
#   ?????????/????????????
catch { set_property STEPS.PHYS_OPT_DESIGN.ARGS.DIRECTIVE AggressiveExplore [get_runs impl_1] }
catch { set_property STEPS.ROUTE_DESIGN.ARGS.DIRECTIVE Explore [get_runs impl_1] }
launch_runs impl_1 -to_step write_bitstream -jobs 8
wait_on_run impl_1
set st [get_property STATUS [get_runs impl_1]]
set prog [get_property PROGRESS [get_runs impl_1]]
puts "  impl_1: status=$st progress=$prog"
if {$prog ne "100%"} {
    puts "IMPL-FAIL"
    exit 1
}
puts "IMPL-OK"

puts "=== STEP 8: copy bit ==="
set bit_src "$ROOT/fpga/vivado_proj_t22/efhi_axu15eg.runs/impl_1/efhi_axu15eg_top.bit"
foreach dst [list \
    "$ROOT/fpga/jtag/efhi_axu15eg.bit" \
    "D:/1.Project/3DGS/DVS_camera/fpga_preprocess_ip/fpga/jtag/efhi_axu15eg.bit"] {
    if {[file exists $bit_src]} {
        file copy -force $bit_src $dst
        puts "  copied -> $dst  ([file size $dst] bytes)"
    }
}

puts "=== ALL DONE ==="
close_project
exit 0
