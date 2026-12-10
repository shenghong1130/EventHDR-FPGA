# ============================================================================
#  resync_ip_sim.ps1 —— 把 rtl/rtl 的最新源码同步到整板仿真用的 IP 打包副本
#
#  ★为什么需要这个脚本（2026-10-31）
#
#  板级测试（tb_xsim_board）**必须用实际的 IP 产物**，也就是
#  Vivado export_simulation 生成在
#      fpga/modesim/modelsim/srcs/ip/system/xil_defaultlib/
#  里的打包副本，而**不是**直接编 rtl/rtl 的源码。原因：
#    · 板级要验的是"上板会综合成什么"，IP 打包后会加 wrapper/端口适配；
#    · 直接抓源码会绕过 wrapper，测出来的东西和 bit 不是一回事。
#
#  但副本是**快照**：改了 rtl/rtl 不同步，整板 TB 就会静默跑旧 RTL。
#  实测过这个坑：改了 drain_ok 的 `!quant_busy` 没同步，整板 TB 跑的
#  仍是旧逻辑，而日志一切正常 —— 属于"假绿灯"。
#
#  正规链路（最彻底，但要跑 Vivado）：
#      fpga/package_ip.tcl      → 覆盖 ipshared/9337/src
#      fpga/export_bd_sim.tcl   → 重新 export_simulation 生成 srcs/ip
#  本脚本是它的**轻量等价物**：只把有差异的 .sv 拷过去并重编对应库，
#  10 秒完成，适合日常迭代。BD/IP 端口变化时必须走正规链路。
#
#  用法（在 msim/ 下）：
#      powershell -File ..\fpga\resync_ip_sim.ps1              # 同步 + 重编
#      powershell -File ..\fpga\resync_ip_sim.ps1 -DryRun      # 只看差异
#      powershell -File ..\fpga\resync_ip_sim.ps1 -NoCompile    # 只拷不编
# ============================================================================
param(
  [switch] $DryRun,
  [switch] $NoCompile
)

$ErrorActionPreference = "Stop"
$msim = "C:\modeltech64_10.6d\win64"
$root = "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai"
$exp  = "$root/fpga/modesim/modelsim"
$pack = "$exp/srcs/ip/system/xil_defaultlib"
$lib  = "$exp/modelsim_lib/msim/xil_defaultlib"

if (-not (Test-Path $pack)) { Write-Error "打包副本目录不存在: $pack"; exit 1 }

# ---- 属于 IP 的文件清单（rtl/rtl 里会被 package_ip 打进去的那些）----
#   只列会进 IP 的；tb/* 不进 IP。新增 RTL 文件时要同步加到这里。
# ---- 头文件清单（在 srcs/incl/ 下，不在 xil_defaultlib）----
#   ★容易漏：efhi_preprocess_defs.svh 定义了 EFHI_SCRATCH_BYTES / 寄存器地址等，
#     改了它但不同步 ⇒ 整板仍用旧宏（宏是编译期常量，跑出来的结果差很多）。
$hdrFiles = @(
  "efhi_preprocess_defs.svh",
  "efhi_arith_funcs.svh"
)

$ipFiles = @(
  "absmax_quant.sv",
  "accum_engine.sv",
  "axi4_to_mig_ui.sv",
  "axi_datamover_mm2s.sv",
  "axi_datamover_model.sv",
  "axi_master_mux.sv",
  "axi_master_mux_multi.sv",
  "ctrl_regs_axi_lite.sv",
  "dm_cmd.sv",
  "efhi_preprocess_top.sv",
  "evt_reader.sv",
  "ldr_path.sv",
  "mig_ui_master.sv",
  "q12_weight.sv",
  "quant_core.sv",
  "scratch_channel.sv",
  "scratch_clear.sv",
  "ui_async_bridge.sv"
)

Write-Host "===== resync_ip_sim: rtl/rtl -> srcs/ip/system/xil_defaultlib ====="

$changed    = @()
$hdrChanged = @()

# ---- 0) 头文件（在 srcs/incl/，改了要全量重编）----
$incl = "$exp/srcs/incl"
foreach ($f in $hdrFiles) {
  $s = "$root/rtl/rtl/$f"
  $p = "$incl/$f"
  if (-not (Test-Path $s)) { Write-Host ("  [skip] 头文件源码不存在: {0}" -f $f); continue }
  if (-not (Test-Path $p)) { Write-Host ("  [NEW ] {0}（srcs/incl 里没有，需走正规 export_simulation）" -f $f); continue }
  $hs = (Get-FileHash $s -Algorithm SHA256).Hash
  $hp = (Get-FileHash $p -Algorithm SHA256).Hash
  if ($hs -ne $hp) {
    Write-Host ("  [DIFF] {0,-28} （头文件，改了要全量重编）" -f $f)
    $hdrChanged += $f
  }
}

foreach ($f in $ipFiles) {
  $s = "$root/rtl/rtl/$f"
  $p = "$pack/$f"
  if (-not (Test-Path $s)) { Write-Host ("  [skip] 源码不存在: {0}" -f $f); continue }
  if (-not (Test-Path $p)) { Write-Host ("  [NEW ] {0}（副本里没有，需走正规 export_simulation）" -f $f); continue }

  $hs = (Get-FileHash $s -Algorithm SHA256).Hash
  $hp = (Get-FileHash $p -Algorithm SHA256).Hash
  if ($hs -ne $hp) {
    $ls = (Get-Item $s).Length; $lp = (Get-Item $p).Length
    Write-Host ("  [DIFF] {0,-28} 副本 {1,7:N0}B -> 源码 {2,7:N0}B" -f $f, $lp, $ls)
    $changed += $f
  }
}

if (($changed.Count -eq 0) -and ($hdrChanged.Count -eq 0)) {
  Write-Host "  所有 IP 文件与头文件已同步，无需操作。"
  exit 0
}

Write-Host ("`n  源码差异 {0} 个，头文件差异 {1} 个" -f $changed.Count, $hdrChanged.Count)

if ($DryRun) {
  Write-Host "  (-DryRun) 不拷贝、不编译。"
  exit 0
}

# ---- 1) 拷贝 ----
foreach ($f in $hdrChanged) {
  Copy-Item "$root/rtl/rtl/$f" "$incl/$f" -Force
  Write-Host ("  copied  {0} -> srcs/incl" -f $f)
}
foreach ($f in $changed) {
  Copy-Item "$root/rtl/rtl/$f" "$pack/$f" -Force
  Write-Host ("  copied  {0}" -f $f)
}

# 头文件变了 ⇒ 所有 .sv 都可能 include 它 ⇒ 强制全量重编
if ($hdrChanged.Count -gt 0) {
  Write-Host "  头文件已变 ⇒ 全量重编所有 IP 文件"
  $changed = $ipFiles | Where-Object { Test-Path "$pack/$_" }
}

if ($NoCompile) {
  Write-Host "  (-NoCompile) 跳过编译。注意：不重编就仍然是旧逻辑！"
  exit 0
}

# ---- 2) 重编 xil_defaultlib ----
#   ★必须带 +incdir+srcs/incl（VIP 头文件）与 +incdir+ipshared 的 defs 路径，
#     否则 efhi_preprocess_defs.svh 找不到。
Write-Host "`n----- 重编 xil_defaultlib -----"
$vlog = Join-Path $msim "vlog.exe"
if (-not (Test-Path $vlog)) { Write-Error "vlog 不存在: $vlog"; exit 1 }

Push-Location $exp
try {
  $args = @("-sv", "-work", "$lib", "-incr", "-mfcu",
            "+incdir+srcs/incl", "+incdir+$pack")
  foreach ($f in $changed) { $args += "$pack/$f" }
  & $vlog @args *>&1 | Out-File -FilePath "$exp/resync_ip_sim.log" -Encoding UTF8

  $c = Get-Content "$exp/resync_ip_sim.log" -Encoding UTF8
  $errs = ($c | Select-String -Pattern "^\*\* Error").Count
  $c | Select-String -Pattern "^\*\* Error|^Errors:|^Warnings:" | ForEach-Object { "  " + $_.Line.Trim() }

  if ($errs -gt 0) {
    Write-Host "`n  ❌ 编译失败，整板 TB 仍是旧逻辑。修好再跑。" -ForegroundColor Red
    exit 1
  }
  Write-Host "`n  ✅ 同步并重编完成。整板 TB 现在跑的就是最新 RTL 的 IP 产物。" -ForegroundColor Green
}
finally {
  Pop-Location
}
