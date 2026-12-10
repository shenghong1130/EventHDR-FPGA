# ============================================================================
#  round_run.ps1 —— 一轮"出bit → 备份 → 上板 → 取证 → 判定 → 出台账"的闭环
#
#  用法：
#    # 只等构建完成 + 备份 + SHA256（不碰板子）
#    pwsh fpga/round_run.ps1 -Tag E -Wait
#
#    # 备份完再上板（约 3 min），并自动判定 + 打印可粘贴的台账段
#    pwsh fpga/round_run.ps1 -Tag E -Wait -Flash
#
#    # 离线复算：解析已有上板日志（验证判定逻辑 / 补记历史）
#    pwsh fpga/round_run.ps1 -Tag X -Parse fpga/jtag/board_B_appflow3.log
#
#  设计约束：
#    1) 不改动 board_B_appflow.tcl 原件 —— 生成 _round_<Tag>.tcl 临时副本
#    2) 判定逻辑与 docs/交接_workbuddy_20261102.md 第五节决策树一一对应
#    3) 只在 -Flash 时操作硬件；默认只做只读/备份动作
# ============================================================================
param(
    [string]$Tag = 'E',
    [string]$Log = 'fpga/build_dbg_run8.out',
    [switch]$Wait,
    [int]$TimeoutMin = 90,
    [switch]$Flash,
    [string]$Parse = ''
)

$ErrorActionPreference = 'Continue'
$R = 'D:/1.Project/3DGS/DVS_camera/efhi_opt_ai'
$implBit = Join-Path $R 'fpga/vivado_proj_t22/efhi_axu15eg.runs/impl_1/efhi_axu15eg_top.bit'
$doneMk = Join-Path $R 'fpga/build_dbg_20261102.done'
$srcTcl = Join-Path $R 'fpga/jtag/board_B_appflow.tcl'
$bakBit = Join-Path $R ('fpga/jtag/efhi_axu15eg_dbg_20261102_' + $Tag + '.bit')

# ---------------------------------------------------------------- 判定函数
function Get-Verdict([hashtable]$reg) {
    $st = $reg['STATUS']; $err = $reg['ERROR_CODE']; $void = $reg['VOID_CNT']
    $sel = $reg['SELFTEST_12C']; $dbg3 = $reg['DBG3']; $ask = $reg['UI_RD_ASKED']

    if ($null -eq $st) { return @{ act = 'PENDING'; msg = '未读到 [res] 行：上板未跑完或日志被截断' } }

    # 自检优先：地址段没译码，其余读数全作废
    if ($null -ne $sel -and $sel -ne 0x5A5A0001) {
        return @{ act = 'DECODE_FAIL'; msg = ('0x12C={0:X8} != 0x5A5A0001 ⇒ 该地址段无译码，其余读数作废；把 VOID 改挂 DBG4 空闲位或新 dbgN_state，重出 bit' -f $sel) }
    }
    if ($null -ne $err -and $err -ne 0) {
        return @{ act = 'ERR'; msg = ('ERROR_CODE={0} ⇒ 先查 DataMover/重放，不是"少 32 拍"问题' -f $err) }
    }
    if ($st -band 0x80) {
        # T_DONE
        if ($st -eq 0xCE) {
            return @{ act = 'DONE'; msg = 'STATUS=0xCE (T_DONE) ⇒ 立刻跑 A 组 + A 档 5 帧回归，确认无副作用后收工' }
        }
    }
    if ($null -ne $void -and $void -ge 24 -and $void -le 48) {
        return @{ act = 'MUX_LOSS'; msg = ('VOID_CNT={0} ≈32 ⇒ 根因 = axi_master_mux_multi 的 ui_rd_ready=1''b1（弹出即丢）⇒ 应用候选修复 A' -f $void) }
    }
    if (($null -eq $void -or $void -eq 0) -and $dbg3 -eq 299968) {
        if ($null -eq $ask) {
            return @{ act = 'NEED_ASKED'; msg = 'VOID=0 且 DBG3=299968 ⇒ 不是"弹出未认领"；但 0x120 ASKED 未读到，补读后再判 A/B 方向' }
        }
        if ($ask -lt 300000) {
            return @{ act = 'ENGINE_SHORT'; msg = ('VOID=0, DBG3=299968, ASKED={0} < 300000 ⇒ 引擎少问（absmax_quant.sv:339 全局模判错位）⇒ 走交接文档 §7-B' -f $ask) }
        }
        return @{ act = 'BRIDGE_SHORT'; msg = ('VOID=0, DBG3=299968, ASKED={0} = 300000 ⇒ 引擎问够了，是桥少发 ⇒ 查 ui_async_bridge / ifq 出口计数' -f $ask) }
    }
    if ($st -eq 0x93) {
        return @{ act = 'STUCK'; msg = ('STATUS=0x93 且 VOID={0}, DBG3={1} ⇒ 卡住但不符合已知四支，需补观测（按第八节纪律先确认 CLEAR_LEN=0）' -f $void, $dbg3) }
    }
    return @{ act = 'UNKNOWN'; msg = ('STATUS={0:X} VOID={1} DBG3={2} 未命中决策树' -f $st, $void, $dbg3) }
}

function Show-Regs([hashtable]$reg, [string]$path) {
    $order = 'SELFTEST_12C', 'VOID_CNT', 'SCAN_BEATS', 'UI_RD_ASKED', 'UI_RD_SEEN', 'DBG3', 'DBG4', 'STATUS', 'ERROR_CODE', 'ACCEPTED', 'ABSMAX'
    Write-Output ""
    Write-Output "==== 读数 ($path) ===="
    foreach ($k in $order) {
        if ($reg.ContainsKey($k)) { Write-Output ("  {0,-14} 0x{1:X8}  ({2})" -f $k, $reg[$k], $reg[$k]) }
        else { Write-Output ("  {0,-14} —未读到—" -f $k) }
    }
}

function Read-Regs([string]$path) {
    $reg = @{}
    if (-not (Test-Path $path)) { return $reg }
    foreach ($ln in (Get-Content -LiteralPath $path -Encoding UTF8)) {
        if ($ln -match '\[res\]\s+(\S+)\s+0x([0-9A-Fa-f]{8})') {
            $reg[$Matches[1]] = [Convert]::ToUInt32($Matches[2], 16)
        }
    }
    return $reg
}

function Show-Record([hashtable]$reg, $v, [string]$bitHash) {
    $g = { param($k) if ($reg.ContainsKey($k)) { '0x{0:X}' -f $reg[$k] } else { '—' } }
    $b3 = if ($reg.ContainsKey('DBG3')) { [string]$reg['DBG3'] } else { '—' }
    Write-Output ""
    Write-Output "==== 可直接追加到 docs/上板验证记录.md 的台账段 ===="
    Write-Output ""
    Write-Output "### R? — $(Get-Date -Format 'yyyy-MM-dd HH:mm') — <一句话改动>"
    Write-Output ""
    Write-Output ("- **结论**：{0} — {1}" -f $v.act, $v.msg)
    Write-Output ("- **读数**：``0x12C={0}`` ``0x134={1}`` ``DBG3={2}`` ``STATUS={3}`` ``ERR={4}`` ``ACC={5}``" -f (& $g 'SELFTEST_12C'), (& $g 'VOID_CNT'), $b3, (& $g 'STATUS'), (& $g 'ERROR_CODE'), (& $g 'ACCEPTED'))
    Write-Output ("- **bit**：``efhi_axu15eg_dbg_20261102_{0}.bit`` / SHA256 前 16 位 ``{1}``" -f $Tag, $bitHash)
    Write-Output  "- **构建**：（WNS/WHS 见上；overlaps 只认最后一次 *** Running vivado 之后）"
    Write-Output  "- **否证**：（本轮排除了哪个假设？证据？）"
    Write-Output ("- **决策**：{0} → 下一轮只改一处：______" -f $v.act)
    Write-Output ""
}

# ---------------------------------------------------------------- 离线解析模式
if ($Parse -ne '') {
    $reg = Read-Regs $Parse
    Show-Regs $reg $Parse
    $v = Get-Verdict $reg
    Write-Output ""
    Write-Output ("==== 判定 ====")    Write-Output ("  {0}: {1}" -f $v.act, $v.msg)    Show-Record $reg $v '(离线解析，无)'
    exit 0
}

# ---------------------------------------------------------------- 1) 等构建
if ($Wait) {
    $dl = (Get-Date).AddMinutes($TimeoutMin)
    Write-Output ("[wait] 等 {0} （最多 {1} min）..." -f $doneMk, $TimeoutMin)
    while (-not (Test-Path $doneMk)) {
        if ((Get-Date) -gt $dl) { Write-Output '[wait] 超时 ⇒ 按交接文档第六节降级（从 L2 起，L1 已生效）'; exit 3 }
        Start-Sleep -Seconds 20
    }
}
if (-not (Test-Path $doneMk)) { Write-Output '[err] 无 .done 标记，构建未完成（先 Move-Item 掉旧标记再构建）'; exit 2 }

$st = (Get-Content -LiteralPath $doneMk -Raw).Trim()
Write-Output ("[build] .done = {0}" -f $st)
if ($st -ne 'BUILD_OK') { Write-Output '[err] 构建失败，看 build_dbg_*.err / 日志尾部'; exit 2 }

# ---------------------------------------------------------------- 2) 备份 + SHA256
if (-not (Test-Path $implBit)) { Write-Output "[err] 找不到 bit: $implBit"; exit 2 }
Copy-Item $implBit $bakBit -Force
$h = (Get-FileHash $bakBit -Algorithm SHA256).Hash
$sz = (Get-Item $bakBit).Length
Write-Output ("[bit ] {0}  {1:N0} B" -f $bakBit, $sz)
Write-Output ("[bit ] SHA256 = {0}" -f $h)

# 时序摘要（只回显，不做判定）
Write-Output "[tim ] 日志中的时序末态："
Select-String -LiteralPath (Join-Path $R $Log) -Pattern 'WNS=|WHS=' -ErrorAction SilentlyContinue |
    Select-Object -Last 3 | ForEach-Object { Write-Output ("        " + $_.Line.Trim()) }

# ---------------------------------------------------------------- 3) 上板
$runTcl = Join-Path $R ('fpga/jtag/_round_' + $Tag + '.tcl')
if ($Flash) {
    if (-not (Test-Path $srcTcl)) { Write-Output "[err] 缺 $srcTcl"; exit 2 }
    $body = Get-Content -LiteralPath $srcTcl -Raw -Encoding UTF8
    $body = [regex]::Replace($body, '(?m)^set BIT .*$', ('set BIT "' + $bakBit + '"'))
    Set-Content -LiteralPath $runTcl -Value $body -Encoding ascii
    Write-Output ("[tcl ] 生成 {0}（BIT 已指向 _{1}.bit）" -f $runTcl, $Tag)

    $bLog = Join-Path $R ('fpga/jtag/board_' + $Tag + '.log')
    Write-Output "[brd ] 上板中（约 3 min）..."
    & 'D:\SoftWare_Install\Xilinx\Vitis\2022.2\bin\xsct.bat' $runTcl 2>&1 | Tee-Object -FilePath $bLog
    Write-Output ("[brd ] 日志 {0}" -f $bLog)
    $reg = Read-Regs $bLog
    Show-Regs $reg $bLog
    $v = Get-Verdict $reg
    Write-Output ""
    Write-Output ("==== 判定 ====")    Write-Output ("  {0}: {1}" -f $v.act, $v.msg)    Show-Record $reg $v $h.Substring(0, 16)
}
else {
    Write-Output ""
    Write-Output "[next] 未上板。确认上一轮记录已写、板子空闲后执行："    Write-Output ("       pwsh fpga/round_run.ps1 -Tag {0} -Flash" -f $Tag)
}
