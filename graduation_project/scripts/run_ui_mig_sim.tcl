# ============================================================================
# run_ui_mig_sim.tcl —— 用**官方 MIG(native UI) + 官方 DDR4 模型**跑最小 TB
#
#   验证对象：rtl/rtl/mig_ui_master.sv（我们的 UI 解耦模块）
#   用法（在仓库根目录）：
#       vivado -mode batch -source fpga/run_ui_mig_sim.tcl
#   或直接用 xsim 三步（脚本内部就是这个）：
#       xvlog -sv <files> ; xelab -L unisims_ver -L secureip tb_ui_mig_official ; xsim -runall
#
#   说明：
#     · 用 XSim（Vivado 自带 unisims/secureip）⇒ MIG PHY 的原语无需额外编库；
#     · MIG 与官方 DDR4 模型都取自仓库里已生成的 native UI 工程
#       dram_eval/.../mig_ui_proj/.../ddr4_mig_ui/rtl 与
#       dram_eval/mig_example/ddr4_mig_ex/imports/ddr4_model.sv；
#     · 全部编译进 work 库，文件顺序不影响模块解析。
# ============================================================================

set here      [file dirname [file normalize [info script]]]
set root      [file normalize [file join $here ".."]]
# ★2026-10-29 修：本 worktree（efhi_opt_ai）里**只复制了 dram_eval 的脚本/日志**，
#   MIG 工程（96.7 MB）与官方颗粒模型（99 MB）都还在**源工程** fpga_preprocess_ip 下。
#   ⇒ 优先用本地（若将来复制进来），否则回退到源工程的绝对路径；不强制复制 196 MB。
# ★2026-10-29 修：同一个 `migui.gen/sources_1/ip/` 下有**两个** MIG IP：
#     · ddr4_mig_ui      —— 之前指向这个，但 TB 例化的不是它
#     · ddr4_native_probe —— **TB 实际例化的就是这个名字**（rtl 完整，含 ui/controller）
#   指向错的 IP ⇒ xelab 报 `Module <ddr4_native_probe> not found`。
set IP_NAME       "ddr4_native_probe"
set ipdir_local   [file join $root "dram_eval" "dram_eval" "mig_ui_proj" "migui.gen" \
                             "sources_1" "ip" $IP_NAME]
set model_local   [file join $root "dram_eval" "mig_example" "ddr4_mig_ex" "imports" "ddr4_model.sv"]
set ext_root      [file normalize [file join $here ".." ".." "fpga_preprocess_ip" "dram_eval"]]
set ipdir_ext     [file join $ext_root "dram_eval" "mig_ui_proj" "migui.gen" \
                             "sources_1" "ip" $IP_NAME]
set model_ext     [file join $ext_root "mig_example" "ddr4_mig_ex" "imports" "ddr4_model.sv"]

if {[file exists $ipdir_local]}  { set ipdir     $ipdir_local }  else { set ipdir     $ipdir_ext }
if {[file exists $model_local]}  { set ddr_model $model_local }  else { set ddr_model $model_ext }

puts "\[ui-sim\] ipdir     = $ipdir"
puts "\[ui-sim\] ddr_model = $ddr_model"
set rundir    [file join $root "msim_ui_mig"]

if {![file exists $ipdir]}     { error "找不到生成的 MIG 目录：$ipdir" }
if {![file exists $ddr_model]} { error "找不到官方 DDR4 模型：$ddr_model" }
file mkdir $rundir
cd $rundir

# ---- 收集文件
#   ★★顺序敏感：SystemVerilog 的 package / interface **必须先于**使用它们的模块编译。
#   实测第一次跑失败原因：只加了 `ddr4_model.sv`，缺它的依赖链 ⇒
#     ERROR: 'arch_package' is not declared        [StateTable.sv:5]
#     ERROR: 'proj_package' is not declared        [StateTableCore.sv:1553]
#     ERROR: 'MAX_ROW_ADDR_BITS'/'MAX_RANKS' 未声明  [StateTableCore.sv:14..32]
#   ⇒ 必须按 arch_defines → arch_package → proj_package → interface → 存储/状态表 → model 的顺序。
set imports [file join $ext_root "mig_example" "ddr4_mig_ex" "imports"]
set files {}

#   ★★再修正：`ddr4_model.sv` 是 **加密**的（`pragma protect begin_protected`），
#   它在加密体内部 `` `include `` 了 StateTable.sv / StateTableCore.sv / MemoryArray.sv /
#   timing_tasks.sv 等片段。这些片段**不能单独编译**（timing_tasks.sv 的 `initial` 在
#   模块外 ⇒ 报 "SystemVerilog keyword 'initial' used in incorrect context"）。
#   ⇒ 只显式编译 package / interface，其余由加密体自己 include。
foreach f {arch_defines.v arch_package.sv proj_package.sv interface.sv ddr4_model.sv} {
    set p [file join $imports $f]
    if {[file exists $p]} {
        lappend files $p
    } else {
        puts "\[ui-sim\] \[警告\] 缺依赖文件：$p"
    }
}

# MIG 的 RTL
#   ★★2026-10-29 修：MIG 的 RTL 分三处，不能只收顶层 `rtl/`：
#     · `rtl/`          —— cal / clocking / controller / ip_top / ui（~49 个）
#     · `ip_1/rtl/`     —— **PHY**（ip_top/ddr4_*_phy.sv + clocking/iob/map）★缺它必报
#                          `Module <ddr4_native_probe_phy> not found`
#     · `ip_0/rtl/`     —— 可能含 MicroBlaze MCS 等其他子 IP
#   ⇒ 用递归收集，把每处 rtl 目录下（含多层子目录）的 *.sv 全收进来。
proc collect_sv {dir outvar} {
    upvar 1 $outvar files
    if {![file isdirectory $dir]} { return }
    foreach f [glob -nocomplain -directory $dir -types f *.sv] { lappend files $f }
    foreach d [glob -nocomplain -directory $dir -types d *] { collect_sv $d files }
}

collect_sv [file join $ipdir "rtl"]     files
collect_sv [file join $ipdir "ip_0" "rtl"] files
collect_sv [file join $ipdir "ip_1" "rtl"] files

# ★校准微控制器（MicroBlaze MCS）：`rtl/cal/*_ddr4_cal_riu.sv` 里例化了
#   `ddr4_native_probe_microblaze_mcs`，其实现只在 `tb/` 下（1.37 MB）。
#   不收它就会报 `Module <ddr4_native_probe_microblaze_mcs> not found`。
set mcs [file join $ipdir "tb" "ddr4_native_probe_microblaze_mcs_0.sv"]
if {[file exists $mcs]} {
    lappend files $mcs
} else {
    puts "\[ui-sim\] \[警告\] 缺 MicroBlaze MCS：$mcs"
}

# 我们的被测模块与 TB
lappend files [file join $root "rtl" "rtl" "mig_ui_master.sv"]
lappend files [file join $root "rtl" "tb" "tb_ui_mig_official.sv"]

# glbl：MIG PHY 的 GSR 需要它（xelab 也要显式带上 glbl 顶层）
set glbl [file join $imports "glbl.v"]
if {[file exists $glbl]} { lappend files $glbl } else { puts "\[ui-sim\] \[警告\] 缺 glbl.v" }

puts "\[ui-sim\] 编译 [llength $files] 个文件..."
foreach f $files { puts "\[ui-sim\]   $f" }

# ---- 编译 / 精化 / 运行
# ★include 搜索路径：PHY 的 `ddr4_*_phy_*Map*.vh` 在 `ip_1/rtl/map/`，
#   而加密 model 的片段（StateTable.sv 等）在 imports/ 下。
#   不加 -i 就会报 `cannot open include file 'ddr4_native_probe_phy_iobMapDDR4.vh'`。
set inc_args {}
foreach d [list $imports \
                [file join $ipdir "ip_1" "rtl" "map"] \
                [file join $ipdir "ip_1" "rtl"] \
                [file join $ipdir "rtl"]] {
    if {[file isdirectory $d]} { lappend inc_args "-i" $d }
}

if {[catch {
  exec xvlog -sv {*}$inc_args {*}$files 2>@1
} msg]} {
  puts "\[ui-sim\] xvlog 失败：$msg"
  exit 1
}

if {[catch {
  # ★glbl 必须作为**第二个顶层**一起 elaborate（MIG PHY 的 GSR 网依赖它）
  exec xelab -L unisims_ver -L secureip -debug typical tb_ui_mig_official glbl -s ui_sim 2>@1
} msg]} {
  puts "\[ui-sim\] xelab 失败（多半是 MIG 还缺 BD 包装或 IP 未 gen 到 simulation）：$msg"
  exit 1
}

if {[catch {
  exec xsim ui_sim -runall 2>@1
} msg]} {
  puts "\[ui-sim\] xsim 失败：$msg"
  exit 1
}

puts "\[ui-sim\] 完成"
