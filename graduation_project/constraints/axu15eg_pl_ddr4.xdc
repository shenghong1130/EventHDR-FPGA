# ============================================================================
# axu15eg_pl_ddr4.xdc —— PL 侧 DDR4（MIG native UI）管脚与时序约束
#
#   来源：ALINX 官方 AXU15EG 参考工程（本机副本）
#         build/alinx_ref/vivado/auto_create_project/src/constraints/ddr4.xdc
#         build/alinx_ref/vivado/auto_create_project/src/constraints/system.xdc
#   本文件由脚本拼接生成，管脚逐条照抄，不做手工转录（避免抄错一个脚 ⇒ 板上起不来）。
#
#   端口命名约定：MIG 的 C0_DDR4 接口在 BD 上命名为 c0_ddr4，
#   综合后层次为 <bd>/c0_ddr4_* ⇒ 本约束用 get_ports 通配匹配。
#
#   MIG 侧时钟：sys_clk_p/n = AL8/AL7（200 MHz 差分），IBUFDS -> BUFG -> c0_sys_clk_i
# ============================================================================

# ---------------------------------------------------------------- 200MHz 差分参考时钟（官方 system.xdc）
set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]

# ---------------------------------------------------------------- 风扇 J10（ALINX 厂家工程 system.xdc）
#
# ★2026-10-29 更正：此处原本写成 `get_ports {fan_tri_o[0]}`（从厂家 Vivado 2020.1 工程
#   直接抄名字），但本设计的顶层端口叫 **`fan`**（`fpga/rtl/efhi_axu15eg_top.v:47-48`
#   `output wire [0:0] fan`，由 BD 的 `fan_const` 驱动）⇒ 名字对不上，
#   `get_ports` 返回空 ⇒ 一直报
#       CRITICAL WARNING: [Common 17-55] 'set_property' expects at least one object
#   ⇒ **J10 从未被约束到任何引脚**，风扇自然不转（引脚被 placer 随机分配）。
#
# ★极性：J10 是**低有效**。依据不是猜的，是反查厂家工程：
#     factory_vivado2020.1/board_test.srcs/.../design_1.bd
#       "xlconstant_0_dout": { "ports": [ "xlconstant_0/dout", "fan" ] }
#       xlconstant_0 → CONST_VAL = 0
#   ⇒ 常 0 驱动才转。本工程 BD 里的 `fan_const` 必须同步为 CONST_VAL=0
#     （用 `fpga/fix_fan_polarity.tcl` 改，8d67fbc 已验证过极性）。
#
#   两个错必须同时修：只改引脚不改正负 ⇒ 风扇反转；只改极不改引脚 ⇒ 引脚没约束。
set_property PACKAGE_PIN J10     [get_ports {fan[0]}]
set_property IOSTANDARD LVCMOS33 [get_ports {fan[0]}]

set_property IOSTANDARD DIFF_SSTL12 [get_ports sys_clk_p]
set_property PACKAGE_PIN AL8 [get_ports sys_clk_p]
set_property PACKAGE_PIN AL7 [get_ports sys_clk_n]
set_property IOSTANDARD DIFF_SSTL12 [get_ports sys_clk_n]
create_clock -period 5.000 -name sys_clk_clk_p -waveform {0.000 2.500} [get_ports sys_clk_p]

# ★已删（2026-10-29）：`get_nets ps_block/design_1_i/util_ds_buf_1/U0/BUFG_O[0]`
#   是官方工程的层次名；本设计的 BD 叫 u_bd/system_i/... ⇒ 这条**从未匹配到任何网络**，
#   一直报 [Common 17-55] expects at least one object。真需要绕过某个 BUFG 时
#   应按实际层次重写，而不是留一条无效语句。

# ★place_design 失败的直接原因（Place 30-716 / 30-99 "IO Clock Placer failed"）：
#   sys_clk_p/n(AL8/AL7) -> IBUFDS -> u_refclk_bufg(BUFGCE) -> clk_200m
#                         -> u_mig/.../gen_mmcme4.u_mmcme_adv_inst(MMCME4_ADV.CLKIN1)
#   placer 把 BUFG 放在 BUFGCE_X0Y23，而 MIG 的 MMCM 被锁在 MMCM_X0Y1
#   => 两个时钟区之间没有专用时钟路由 => "Sub-optimal placement for a
#      global clock-capable IO pin-BUFGCE-MMCM pair"。
#   与上面那条 BUFG_O[0] 是同类问题（原作者已用同一手法绕过 ps_block 的 BUFG）。
#   Vivado 在报错信息里直接给出了这一行。
#   代价：clk_200m 走 backbone 而非专用时钟树，时钟偏斜略大；
#         对 MIG 参考时钟（只进 MMCM 做倍频）可以接受，但需在实现后看时序报告确认。
set_property CLOCK_DEDICATED_ROUTE BACKBONE [get_nets clk_200m]

# ---------------------------------------------------------------- DDR4 管脚（官方 ddr4.xdc）
set_property PACKAGE_PIN  AN9  [ get_ports "c0_ddr4_adr[0]" ]
set_property PACKAGE_PIN  AN6  [ get_ports "c0_ddr4_adr[1]" ]
set_property PACKAGE_PIN  AN7  [ get_ports "c0_ddr4_adr[2]" ]
set_property PACKAGE_PIN  AP5  [ get_ports "c0_ddr4_adr[3]" ]
set_property PACKAGE_PIN  AK8  [ get_ports "c0_ddr4_adr[4]" ]
set_property PACKAGE_PIN  AP7  [ get_ports "c0_ddr4_adr[5]" ]
set_property PACKAGE_PIN  AM10 [ get_ports "c0_ddr4_adr[6]" ]
set_property PACKAGE_PIN  AN8  [ get_ports "c0_ddr4_adr[7]" ]
set_property PACKAGE_PIN  AK7  [ get_ports "c0_ddr4_adr[8]" ]
set_property PACKAGE_PIN  AP10 [ get_ports "c0_ddr4_adr[9]" ]
set_property PACKAGE_PIN  AM6  [ get_ports "c0_ddr4_adr[10]" ]
set_property PACKAGE_PIN  AM8  [ get_ports "c0_ddr4_adr[11]" ]
set_property PACKAGE_PIN  AP4  [ get_ports "c0_ddr4_adr[12]" ]
set_property PACKAGE_PIN  AP8  [ get_ports "c0_ddr4_adr[13]" ]
set_property PACKAGE_PIN  AJ9  [ get_ports "c0_ddr4_adr[14]" ]
set_property PACKAGE_PIN  AP6 [ get_ports "c0_ddr4_adr[15]" ]
set_property PACKAGE_PIN  AP11  [ get_ports "c0_ddr4_adr[16]" ]


set_property PACKAGE_PIN  AJ10 [ get_ports "c0_ddr4_ba[0]" ]
set_property PACKAGE_PIN  AP9  [ get_ports "c0_ddr4_ba[1]" ]
set_property PACKAGE_PIN  AL10 [ get_ports "c0_ddr4_bg[0]" ]
set_property PACKAGE_PIN  AL6  [ get_ports "c0_ddr4_ck_t[0]" ]
set_property PACKAGE_PIN  AL5  [ get_ports "c0_ddr4_ck_c[0]" ]
set_property PACKAGE_PIN  AK10 [ get_ports "c0_ddr4_cke[0]" ]
set_property PACKAGE_PIN  AM9  [ get_ports "c0_ddr4_act_n" ]
set_property PACKAGE_PIN  AM5  [ get_ports "c0_ddr4_reset_n" ]
set_property PACKAGE_PIN  AK9  [ get_ports "c0_ddr4_odt[0]" ]
set_property PACKAGE_PIN  AN4 [ get_ports "c0_ddr4_cs_n[0]" ]

set_property PACKAGE_PIN AH2 [ get_ports "c0_ddr4_dm_dbi_n[0]" ]
set_property PACKAGE_PIN AH1 [ get_ports "c0_ddr4_dqs_t[0]" ]
set_property PACKAGE_PIN AJ1 [ get_ports "c0_ddr4_dqs_c[0]" ]
set_property PACKAGE_PIN AE2 [ get_ports "c0_ddr4_dq[0]" ]
set_property PACKAGE_PIN AG3 [ get_ports "c0_ddr4_dq[1]" ]
set_property PACKAGE_PIN AD1 [ get_ports "c0_ddr4_dq[2]" ]
set_property PACKAGE_PIN AF2 [ get_ports "c0_ddr4_dq[3]" ]
set_property PACKAGE_PIN AD2 [ get_ports "c0_ddr4_dq[4]" ]
set_property PACKAGE_PIN AH3 [ get_ports "c0_ddr4_dq[5]" ]
set_property PACKAGE_PIN AE1 [ get_ports "c0_ddr4_dq[6]" ]
set_property PACKAGE_PIN AF1 [ get_ports "c0_ddr4_dq[7]" ]


set_property PACKAGE_PIN AE5 [ get_ports "c0_ddr4_dm_dbi_n[1]" ]
set_property PACKAGE_PIN AJ6 [ get_ports "c0_ddr4_dqs_t[1]" ]
set_property PACKAGE_PIN AJ5 [ get_ports "c0_ddr4_dqs_c[1]" ]
set_property PACKAGE_PIN AE3 [ get_ports "c0_ddr4_dq[8]" ]
set_property PACKAGE_PIN AH4 [ get_ports "c0_ddr4_dq[9]" ]
set_property PACKAGE_PIN AD4 [ get_ports "c0_ddr4_dq[10]" ]
set_property PACKAGE_PIN AG4 [ get_ports "c0_ddr4_dq[11]" ]
set_property PACKAGE_PIN AE4 [ get_ports "c0_ddr4_dq[12]" ]
set_property PACKAGE_PIN AG5 [ get_ports "c0_ddr4_dq[13]" ]
set_property PACKAGE_PIN AF3 [ get_ports "c0_ddr4_dq[14]" ]
set_property PACKAGE_PIN AJ4 [ get_ports "c0_ddr4_dq[15]" ]

set_property PACKAGE_PIN AH7 [ get_ports "c0_ddr4_dm_dbi_n[2]" ]
set_property PACKAGE_PIN AE8 [ get_ports "c0_ddr4_dqs_t[2]" ]
set_property PACKAGE_PIN AF8 [ get_ports "c0_ddr4_dqs_c[2]" ]
set_property PACKAGE_PIN AD6 [ get_ports "c0_ddr4_dq[16]" ]
set_property PACKAGE_PIN AG8 [ get_ports "c0_ddr4_dq[17]" ]
set_property PACKAGE_PIN AF6 [ get_ports "c0_ddr4_dq[18]" ]
set_property PACKAGE_PIN AF7 [ get_ports "c0_ddr4_dq[19]" ]
set_property PACKAGE_PIN AD7 [ get_ports "c0_ddr4_dq[20]" ]
set_property PACKAGE_PIN AH8 [ get_ports "c0_ddr4_dq[21]" ]
set_property PACKAGE_PIN AE7 [ get_ports "c0_ddr4_dq[22]" ]
set_property PACKAGE_PIN AG6 [ get_ports "c0_ddr4_dq[23]" ]

set_property PACKAGE_PIN AE10 [ get_ports "c0_ddr4_dm_dbi_n[3]" ]
set_property PACKAGE_PIN AF11 [ get_ports "c0_ddr4_dqs_t[3]" ]
set_property PACKAGE_PIN AG11 [ get_ports "c0_ddr4_dqs_c[3]" ]
set_property PACKAGE_PIN AE12 [ get_ports "c0_ddr4_dq[24]" ]
set_property PACKAGE_PIN AG9	[ get_ports "c0_ddr4_dq[25]" ]
set_property PACKAGE_PIN AH11 [ get_ports "c0_ddr4_dq[26]" ]
set_property PACKAGE_PIN AE9 [ get_ports "c0_ddr4_dq[27]" ]
set_property PACKAGE_PIN AH12 [ get_ports "c0_ddr4_dq[28]" ]
set_property PACKAGE_PIN AG10 [ get_ports "c0_ddr4_dq[29]" ]
set_property PACKAGE_PIN AF12	[ get_ports "c0_ddr4_dq[30]" ]
set_property PACKAGE_PIN AD10 [ get_ports "c0_ddr4_dq[31]" ]

set_property INTERNAL_VREF 0.6 [get_iobanks 65]



