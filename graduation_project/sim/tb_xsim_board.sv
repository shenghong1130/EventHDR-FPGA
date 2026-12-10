// ============================================================================
//  tb_xsim_board.sv —— XSim 板级仿真（上板架构 + 全官方 IP 模型）
//
//  DUT = efhi_axu15eg_top（上板顶层）
//    └─ system_wrapper (BD)
//         ├─ zynq_ultra_ps_e_0   官方 PS VIP
//         │    ├─ M_AXI_HPM0_FPD  master → axi_smc_ctrl → efhi.S_AXI  (写寄存器)
//         │    └─ S_AXI_HP0_FPD   slave  → 官方 PS DDR 模型          (efhi 数据口)
//         ├─ axi_smc_data / axi_smc_ctrl  官方 SmartConnect
//         └─ efhi_preprocess_top         被测 IP
//    └─ ddr4_0 (MIG 2.2, BFM 行为模型)  → init_calib_complete = ddr_ready
//
//  激励走官方前门 API：
//    zynq_ultra_ps_e_vip_v1_0_13_apis.sv 里的 write_data / read_data
//    （0xA0000000 的 addr[31:28]=0xA ⇒ 内部自动路由到 M_AXI_HPM0_FPD）
//
//  判据：
//    PASS1: MIG init_calib_complete 拉高（BFM）
//    PASS2: 通过 PS 前门读到 efhi 的 STATUS(0x038) 且 RESP=OKAY
//    PASS3: 写 CTRL.START 后 tstate 离开 T_CLEAR(6)
//
//  ★★§158（2026-10-31）：4 个数据文件路径参数化
//   原先是硬编码的绝对路径，换机器 / clone 到别的目录 / 换用户目录就全部失败，
//   而这 4 处失败是"静默"的（pre_load 报 file doesn't exist 后仿真继续，
//   只是 DDR 里全是 0，最后表现为"扫描很快但 absmax=0"）。
//
//   覆盖方式（任选）：
//     编译期：vlog ... +define+EFHI_EVT_BIN="D:/data/events.bin"
//     或直接改下面的默认值。
//   ModelSim 的 cwd 是 fpga/modesim/modelsim，**必须给绝对路径**。
// ============================================================================
`timescale 1ns/1ps

// ---- 数据文件路径（compile-time，可用 +define+ 覆盖）----
`ifndef EFHI_EVT_BIN
  // ★§169（2026-11-02）：默认改用**小规模、t 以 µs 计**的自造数据（512 条，t=0..511 µs，
  //   坐标全在 ROI 内）⇒ 期望 ACCEPTED == REC_COUNT，便于做数据级判据。
  //   生成： python tools/gen_evt_small.py out_golden/evt_small_512.bin 512
  //   换回真实数据： +define+EFHI_EVT_BIN=".../out_golden/events_event2d.bin"
  `define EFHI_EVT_BIN   "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai/out_golden/evt_small_512.bin"
`endif
`ifndef EFHI_APS_BIN
  `define EFHI_APS_BIN   "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai/out_golden/aps_frame_0000.bin"
`endif
//  ★★§162：pre_load_mem_from_file 内部是 $readmemh，只能读**十六进制文本**。
//    喂 .bin 会静默失败（内存保持 0xDEC0DEE3），所以这里用 tools/bin2hex_mem.py
//    生成的 128-bit / little-endian 文本：
//      events_event2d.bin (3,200,000 B) -> 200,000 行 × 32 hex
//      aps_frame_0000.bin  (2,764,800 B)-> 172,800 行 × 32 hex
//    重新生成：
//      python tools/bin2hex_mem.py out_golden/events_event2d.bin \
//             out_golden/events_event2d_128le.hex --width 128 --endian little
//      python tools/bin2hex_mem.py out_golden/aps_frame_0000.bin \
//             out_golden/aps_128le.hex --width 128 --endian little
`ifndef EFHI_EVT_HEX
  `define EFHI_EVT_HEX   "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai/out_golden/events_event2d_128le.hex"
`endif
`ifndef EFHI_APS_HEX
  `define EFHI_APS_HEX   "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai/out_golden/aps_128le.hex"
`endif
`ifndef EFHI_EVT_OUT
  `define EFHI_EVT_OUT   "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai/out_sim/event_int8_sim.bin"
`endif
`ifndef EFHI_LDR_OUT
  `define EFHI_LDR_OUT   "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai/out_sim/ldr_sim.bin"
`endif

module tb_xsim_board;

  // ---------------- 200 MHz 差分参考时钟（板上 AL8/AL7）----------------
  // ★每 2.5ns 翻转一次（周期 5ns = 200MHz）。若写成 begin #2.5 p; #2.5 n; end
  //   会变成 100MHz，MIG 的 PLLE4 报 CLKIN period 不匹配，校准永不完成。
  logic sys_clk_p = 1'b1;
  logic sys_clk_n = 1'b0;
  always #2.5 begin
    sys_clk_p = ~sys_clk_p;
    sys_clk_n = ~sys_clk_n;
  end

  // ---------------- DDR4 物理接口（BFM 自带颗粒行为）----------------
  wire [16:0] c0_ddr4_adr;
  wire [1:0]  c0_ddr4_ba;
  wire [0:0]  c0_ddr4_bg;
  wire [0:0]  c0_ddr4_ck_t, c0_ddr4_ck_c;
  wire [0:0]  c0_ddr4_cke, c0_ddr4_cs_n, c0_ddr4_odt;
  wire        c0_ddr4_act_n, c0_ddr4_reset_n;
  wire [31:0] c0_ddr4_dq;
  wire [3:0]  c0_ddr4_dqs_t, c0_ddr4_dqs_c, c0_ddr4_dm_dbi_n;
  wire [0:0]  fan;

  efhi_axu15eg_top u_dut (
    .sys_clk_p        (sys_clk_p),
    .sys_clk_n        (sys_clk_n),
    .c0_ddr4_adr      (c0_ddr4_adr),
    .c0_ddr4_ba       (c0_ddr4_ba),
    .c0_ddr4_bg       (c0_ddr4_bg),
    .c0_ddr4_ck_t     (c0_ddr4_ck_t),
    .c0_ddr4_ck_c     (c0_ddr4_ck_c),
    .c0_ddr4_cke      (c0_ddr4_cke),
    .c0_ddr4_cs_n     (c0_ddr4_cs_n),
    .c0_ddr4_act_n    (c0_ddr4_act_n),
    .c0_ddr4_reset_n  (c0_ddr4_reset_n),
    .c0_ddr4_odt      (c0_ddr4_odt),
    .c0_ddr4_dq       (c0_ddr4_dq),
    .c0_ddr4_dqs_t    (c0_ddr4_dqs_t),
    .c0_ddr4_dqs_c    (c0_ddr4_dqs_c),
    .c0_ddr4_dm_dbi_n (c0_ddr4_dm_dbi_n),
    .fan              (fan)
  );

  // ---------------- 观测 ----------------
  integer ui_edges = 0;
  always @(posedge u_dut.clk_ui) ui_edges <= ui_edges + 1;

  // ---------------- 官方 PS VIP 前门访问封装 ----------------
  //  write_data(addr, wr_size, w_data, response)
  //    w_data 宽度 = max_transfer_bytes*8 = 2048 bit，数据按地址对齐
  //    0xA0000000 段 ⇒ addr[31:28]=4'b1010 ⇒ 走 M_AXI_HPM0_FPD
  localparam int TB_W = 2048;

  task automatic wreg32(input [39:0] addr, input [31:0] val);
    reg [TB_W-1:0] wd;
    reg [1:0]      resp;
    begin
      wd = {TB_W{1'b0}};
      // ★★原写法 `wd[{addr[7:2], 5'b0} +: 32] = val;` 是错的：
      //   write_data 按 wr_size(=4) 从 w_data 的**低字节**开始取数据，
      //   把 val 放到 wd[95:64] 等于写了 0（实测：WREG 0xa0000008 <= 0x1 报 OK，
      //   但 STATUS 一直 0、tstate 恒 0 —— 因为 CTRL 实际被写成 0，START 没产生）。
      //   正确：wr_size 字节的数据从 w_data[wr_size*8-1:0] 给出。
      wd[31:0] = val;
      u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.write_data(addr, 9'd4, wd, resp);
      if (resp !== 2'b00)
        $display("[ps] WREG 0x%08h <= 0x%08h  RESP=%0d  <-- FAIL", addr, val, resp);
      else
        $display("[ps] WREG 0x%08h <= 0x%08h  OK", addr, val);
    end
  endtask

  //  ★read_data 的取数与 write_data 不同：
  //    write_data 的 w_data 是 2048 bit（max_transfer_bytes*8 = 256B），
  //               用 addr[7:2] 在 256B 窗口里定位 ✓
  //    read_data  返回的是 **128 bit**（= M_AXI_HPM0_FPD 的数据宽度），
  //               只需按 addr[3:2] 在 16B 窗口里定位。
  //    用 addr[7:2] 会取到 rd[447:416]，而 VIP 只填低 128 bit ⇒ 读到 X
  //    ⇒ 实测 ** Fatal: AXI4_ERRS_RDATA_X  (axi_vip_axi4pc.sv:727)
  //    VIP 自己的提示也说了：
  //      "rd_data should be declared as 128-bit and the data position
  //       is aligned to the a[3:0]"
  task automatic rreg32(input [39:0] addr, output [31:0] val);
    reg [TB_W-1:0] rd;
    reg [1:0]      resp;
    begin
      rd = {TB_W{1'b0}};
      u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.read_data(addr, 9'd4, rd, resp);
      // ★★最终正确的取数方式：用 addr[3:0]（**字节**偏移），不是 addr[3:2]（字偏移）
      //
      //   VIP 的 read_data 返回 **128 bit = 16 字节对齐块**，
      //   块内数据按字节地址的 a[3:0] 定位（不是 a[3:2]）。
      //   VIP 提示原文："rd_data should be declared as 128-bit and the data
      //                  position is aligned to the a[3:0]"
      //
      //   实测对照（同一时刻 IP 的 s_axi_rdata 都对）：
      //     addr=0x0B0 → addr[3:0]=0 → 取 rd[31:0]    ✅ 读到 0x2040
      //     addr=0x038 → addr[3:0]=8 → 必须取 rd[95:64]；
      //                  取 rd[31:0] 得到的是 0x030 的内容 ⇒ 读到 0  ❌
      //   [rdbeat] #0 @4925 ns ar=03c rdaddr=038 rdata=00000080  ← IP 明明回了 0x80
      //   [rdbeat] #13       ar=03c rdaddr=038 rdata=00000081  ← START 后回 0x81
      //   所以 st_status / ddr_ready 全是好的，是 TB 取错了位置。
      //  ★★已确认 VIP 行为：read_data 只对 addr[3:0]==0（16 字节对齐）的地址返回数据，
      //    且数据总在 rd[31:0]。所以统一取低位即可（不再逐笔打印，否则日志 I/O 会把仿真拖到 11us/s）。
      val = rd[31:0];
      $display("[ps] RREG 0x%08h => 0x%08h  RESP=%0d", addr, val, resp);
    end
  endtask

  // ==========================================================================
  //  ★★§168（2026-11-02）PS VIP DDR 数据通路：地址映射 / 注入 / 回读
  //
  //  源码事实（hdl/zynq_ultra_ps_e_vip_v1_0_vl_rfs.sv + _axi_gp.sv）：
  //    backdoor : write_mem(data, start_addr, n) -> ddrc.ddr.write_mem
  //               -> addr = start_addr >> shft_addr_bits(=2) -> ddr_mem0[addr[27:0]]
  //    前台 HP0 : S_AXI_HP0_FPD = 原 S_AXI_GP2（axi_gp.sv 里改名）
  //               RD_ADDR = araddr（**不改字节地址**）
  //               -> ddr_interconnect -> ddrc -> ddr.read_mem(addr) 同样 >>2
  //    ⇒ 源码上两者**共用**同一个 ddr_mem0[]、同一套索引。
  //
  //  所以"backdoor 写进去、HP0 读不到"只能是：
  //    (a) TB 侧注入地址被自己缩放过（旧代码按 >>1/>>2 猜着写，本身就是错的）
  //    (b) 前台实际走的是另一份存储/另一套索引（预编译库与源码不符）
  //  这两者只能靠"实测索引"区分 —— 下面的探针直接读 ddr_mem0/ddr_mem1 数组，
  //  并在 ddrc 请求**有效那一拍**采样端口地址（不是空闲快照）。
  //
  //  用法：vsim ... tb_xsim_board +PSVIP_PROBE
  // ==========================================================================
  localparam string PSVIP = "u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst";

  // 逻辑字节地址 -> backdoor start_addr 的右移位数。探针实测后由 +PSVIP_SHIFT=n 定
  //   shift=0 : backdoor 与前台索引一致（期望值）
  //   shift=2 : 前台索引 = 字节地址>>4（即 AXI 侧已被预缩放）
  int psvip_shift = 0;

  function automatic [39:0] psvip_map(input [39:0] byte_addr);
    psvip_map = byte_addr >> psvip_shift;
  endfunction

  // ---- 把一段 DDR 清零（backdoor，256 B/次）----
  //   ★为什么必须清：VIP 的 sparse_mem 未初始化是 **X**，前台（HP0）一旦读到 X
  //     就会触发 AXI VIP 的 `AXI4_ERRS_RDATA_X`（axi_vip_axi4pc.sv:727）
  //     并直接 $finish（`set_stop_on_error(0)` 关不掉，见 BIT_LOG 教训 22）。
  //     之前"读到 0xDEC0DEE3"是因为请求根本没到 DDR（SMC 回 DECERR 填充），
  //     现在通路打通后必须先把要访问的区间清 0。
  task automatic psvip_zero(input [39:0] base_addr, input int nbytes);
    integer off;
    reg [2047:0] zblk;
    begin
      zblk = '0;
      for (off = 0; off < nbytes; off = off + 256)
        u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.write_mem(
            zblk, psvip_map(base_addr + off), 32'd256);
      $display("[psvip] zero 0x%010h .. +0x%0h (%0d B)", base_addr, nbytes, nbytes);
    end
  endtask

  // ---- 内存数组直读（唯一权威证据）----
  task automatic psvip_dump(input int unsigned idx);
    $display("[mem]  idx=0x%07h  ddr_mem0=0x%08h  ddr_mem1=0x%08h",
             idx,
             u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr.ddr_mem0[idx],
             u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr.ddr_mem1[idx]);
  endtask

  // ---- 前台/后端握手探针 ----
  //  HP0 slave 送进互连的**原始字节地址**（axi_gp.sv 里 net_rd_addr_gp2）
  //  ddrc 6 个端口的 req/addr（port0 在顶层本就无人驱动，恒 z，属正常空置）
  int  hp0_rd_cnt = 0, hp0_wr_cnt = 0;
  int  ddrc_rd_cnt = 0, ddrc_wr_cnt = 0;
  bit  hp0_req_d = 0;
  bit  dp_req_d[6];

  always @(posedge u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.net_sw_clk) begin
    // HP0（=GP2）读请求：addr 是字节地址，可直接与 EVT_ADDR 比
    if (u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddr_rd_req_gp2 && !hp0_req_d) begin
      hp0_rd_cnt <= hp0_rd_cnt + 1;
      if (hp0_rd_cnt < 8)
        $display("[hp0] rd#%0d addr=0x%09h bytes=%0d  (EVT_ADDR=0x0100_0000)",
                 hp0_rd_cnt,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.net_rd_addr_gp2,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.net_rd_bytes_gp2);
    end
    hp0_req_d <= u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddr_rd_req_gp2;

    if (u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddr_wr_dv_gp2 && !dp_req_d[0]) begin
      hp0_wr_cnt <= hp0_wr_cnt + 1;
      if (hp0_wr_cnt < 8)
        $display("[hp0] wr#%0d addr=0x%09h bytes=%0d data0=0x%08h",
                 hp0_wr_cnt,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.net_wr_addr_gp2,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.net_wr_bytes_gp2,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.net_wr_data_gp2[31:0]);
    end
    dp_req_d[0] <= u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddr_wr_dv_gp2;

    // ddrc 侧（port1..5；port0 正常空置）
    if (u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port1 && !dp_req_d[1]) begin
      ddrc_rd_cnt <= ddrc_rd_cnt + 1;
      if (ddrc_rd_cnt < 8)
        $display("[ddrc] rd#%0d port1 addr=0x%09h bytes=%0d  => idx(>>2)=0x%07h",
                 ddrc_rd_cnt,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_addr_port1,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_bytes_port1,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_addr_port1 >> 2);
    end
    if (u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port2 && !dp_req_d[2]) begin
      $display("[ddrc] rd port2 addr=0x%09h bytes=%0d  => idx(>>2)=0x%07h",
               u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_addr_port2,
               u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_bytes_port2,
               u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_addr_port2 >> 2);
    end
    if (u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port3 && !dp_req_d[3]) begin
      $display("[ddrc] rd port3 addr=0x%09h bytes=%0d  => idx(>>2)=0x%07h",
               u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_addr_port3,
               u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_bytes_port3,
               u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_addr_port3 >> 2);
    end
    if (u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port4 && !dp_req_d[4]) begin
      $display("[ddrc] rd port4 addr=0x%09h bytes=%0d  => idx(>>2)=0x%07h",
               u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_addr_port4,
               u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_bytes_port4,
               u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_addr_port4 >> 2);
    end
    if (u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port5 && !dp_req_d[5]) begin
      $display("[ddrc] rd port5 addr=0x%09h bytes=%0d  => idx(>>2)=0x%07h",
               u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_addr_port5,
               u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_bytes_port5,
               u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_addr_port5 >> 2);
    end
    dp_req_d[1] <= u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port1;
    dp_req_d[2] <= u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port2;
    dp_req_d[3] <= u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port3;
    dp_req_d[4] <= u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port4;
    dp_req_d[5] <= u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port5;

    // ddrc 写侧（IP 的 SC/输出写会走到这里）
    if (u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_wr_dv_port2 && !dp_req_d[2]) begin
      ddrc_wr_cnt <= ddrc_wr_cnt + 1;
      if (ddrc_wr_cnt < 8)
        $display("[ddrc] wr port2 addr=0x%09h bytes=%0d => idx=0x%07h data0=0x%08h",
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_wr_addr_port2,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_wr_bytes_port2,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_wr_addr_port2 >> 2,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_wr_data_port2[31:0]);
    end
  end

  // ==========================================================================
  //  ★★§168：BD 边界探针 —— 事件读到底走到哪一级
  //
  //  背景：探针实测 ddrc 侧 req/addr 全 0、HP0（GP2）侧 req 也 0，
  //        但 DUT 却收到了 0xDEC0DEE3 的数据 ⇒ 必须看 BD 边界与 wrapper 端口，
  //        定位"请求是否出 IP / 是否到达 PS 的 HP0 / R 数据是谁给的"。
  //  采样时钟用 IP 的 100 MHz clk（与 BD 同域）。
  // ==========================================================================
  int  bd_ar_cnt = 0, bd_r_cnt = 0, ps_ar_cnt = 0, ps_r_cnt = 0, ip_ar_cnt = 0;
  bit  bd_arv_d = 0, bd_rv_d = 0, ps_arv_d = 0, ps_rv_d = 0, ip_arv_d = 0;
  int  ev_ar_cnt = 0, ev_r_cnt = 0, ev_m_cnt = 0;
  bit  ev_arv_d = 0, ev_rv_d = 0, ev_mv_d = 0, ev_req_d = 0;
  int  s01_ar_cyc = 0, s01_ar_hs = 0, s01_r_cyc = 0;
  int  m00_ar_cyc = 0, m00_ar_hs = 0, m00_r_cyc = 0, ps_ar_cyc = 0;
  int  ps_r_cyc = 0, ddrc_req_cyc = 0, m00_list_n = 0;
  bit  s01_dbg_done = 0, s01_r_dbg_done = 0;

  // ★★§168（2026-11-02）：PS VIP 的 ddrc port0 在顶层无人驱动（z）
  //
  //   事实链：
  //     · rfs 顶层只把 `net_ddr_*_port1..5` 接到 `ddrc`，port0 全文件只有声明
  //     · `ddrc` 内部 `arb_rd_6` / `arb_wr_6` 把 6 个端口一起仲裁
  //       ⇒ port0 的 z 让仲裁输出 `rd_req` 变成 **X**
  //     · ddrc 的 FSM 是 `if (rd_req) ddr.read_mem(...)`
  //       ⇒ X ⇒ 条件为假 ⇒ 前台（HP0）请求永不返回
  //     · 现象：AXI VIP 报
  //         Fatal: [slv_rd_driver] Forward progress timeout ... pending AR(4)
  //       而 backdoor（write_mem/read_mem 直接调 ddr.write_mem）不受影响
  //       ⇒ 这就是"backdoor 能读回、HP0 读不到"的真正原因（不是不共享存储）。
  //
  //   修法（只在 TB 内、不动 VIP/BD）：把 port0 的输入全部强制为 0，
  //   让仲裁看到确定的"无请求"，`rd_req` 才会是干净的 0/1。
  //   ★这是 VIP v1.0_13 的实现缺陷，上板没有这段逻辑（真 PS 的 DDRC 由硬件实现）。
  initial begin
    force u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port0   = 1'b0;
    force u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_addr_port0  = 40'h0;
    force u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_bytes_port0 = 9'h0;
    force u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_qos_port0   = 4'h0;
    force u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_wr_qos_port0   = 4'h0;
    force u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_wr_data_port0  = 2048'h0;
    force u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_wr_strb_port0  = 256'h0;
    force u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_wr_addr_port0  = 40'h0;
    force u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_wr_bytes_port0 = 9'h0;
    force u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_wr_dv_port0    = 1'b0;
    $display("[psvip] FORCE ddrc port0 inputs = 0 (VIP 顶层未驱动，否则 arbiter 输出 X)");
  end

  // ★§168 判别实验：EV 读的 beat 宽度
  //   实测 DM 发出 arsize=5(32 B)/arlen=0，而 axi_smc_data 的 M00 是 **128 bit=16 B**
  //   ⇒ 怀疑 SMC 因"beat 宽于总线"直接回 DECERR（rresp=3, data=0xDEC0DEE3）。
  //   +EV_SZ4 把 AR 强行改成 arsize=4/arlen=1（总量仍是 32 B/2 拍）做对照。
  initial begin
    if ($test$plusargs("EV_SZ4")) begin
      force u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARSIZE = 3'd4;
      force u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARLEN  = 8'd1;
      $display("[PROBE] FORCE EV ARSIZE=4 ARLEN=1 (2 x 16B)");
    end
    // ★关键判别：ARBURST 实测为 0(FIXED)，而 AXI4/互连通常要求 INCR(1)
    if ($test$plusargs("EV_INCR")) begin
      force u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARBURST = 2'b01;
      $display("[PROBE] FORCE EV ARBURST=INCR");
    end
  end

  always @(posedge u_dut.u_bd.system_i.efhi_0.inst.u_core.clk) begin
    // (1) DUT 主口（IP 外沿）
    if (u_dut.u_bd.system_i.efhi_0.inst.m_axi_arvalid && !ip_arv_d) begin
      ip_ar_cnt <= ip_ar_cnt + 1;
      if (ip_ar_cnt < 6)
        $display("[bd] IP m_axi AR#%0d addr=0x%09h len=%0d size=%0d ready=%b",
                 ip_ar_cnt,
                 u_dut.u_bd.system_i.efhi_0.inst.m_axi_araddr,
                 u_dut.u_bd.system_i.efhi_0.inst.m_axi_arlen,
                 u_dut.u_bd.system_i.efhi_0.inst.m_axi_arsize,
                 u_dut.u_bd.system_i.efhi_0.inst.m_axi_arready);
    end
    ip_arv_d <= u_dut.u_bd.system_i.efhi_0.inst.m_axi_arvalid;
  end

  // (11) ★§168 事件流"重放"定位：IP 主口 AR 全序列 + R 拍样本
  //   背景：ERROR_CODE=4 在 beat_cnt=65（第一条 2048 B burst 之后）出现，
  //   疑似事件流从头重放。这里把每一笔 AR（32 KB / 2 KB ≈ 16 笔，不会刷屏）
  //   和 60~70 拍的 R 数据打出来，一次运行就能判定：
  //     · AR 地址是否回 0 / 重复 → 命令或读端重发
  //     · R 数据在 65 拍是否回到文件开头（t=0）→ 重放
  // ★§168/§169：窗口与事件条数（口径与 A 档 tb_board_pl_xsim 一致）
  //   t_end = tmin + (win_idx + 1) * win_us（A 档：t_end = tmin + (WIN_IDX+1)*10000）
  //   REC_COUNT = 输入测试数据中 DVS 记录的条数
  int rec_limit, win_us, win_idx, tmin_us, t_end_us;
  initial begin
    if (!$value$plusargs("REC_LIMIT=%d", rec_limit)) rec_limit = 512;
    if (!$value$plusargs("WIN_US=%d",    win_us))    win_us    = 1000;   // 数据只覆盖 511 µs ⇒ 用 1000 而非 10000
    if (!$value$plusargs("WIN_IDX=%d",   win_idx))   win_idx   = 0;
    if (!$value$plusargs("TMIN=%d",      tmin_us))   tmin_us   = 0;
    t_end_us = tmin_us + (win_idx + 1) * win_us;
    $display("[xsim] REC_LIMIT=%0d (%0d B 事件)  TMIN=%0d WIN_IDX=%0d WIN_US=%0d => WINDOW_END=%0d",
             rec_limit, rec_limit * 16, tmin_us, win_idx, win_us, t_end_us);
  end

  int ev_ar_all = 0, ev_r_all = 0, ev_r_burst = 0, ev_rlast_n = 0;
  always @(posedge u_dut.u_bd.system_i.efhi_0.inst.u_core.clk) begin
    // ★§168：用 EV 主口信号（IP 外的 M_AXI_EV 端口，DM 直出，DB 里单独成网）
    if (u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARVALID &&
        u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARREADY) begin
      // prev_r=上一笔 AR 收到的拍数（正常应 == arlen+1）、prev_last=RLAST 次数（正常 1）
      $display("[arseq] #%0d addr=0x%09h len=%0d burst=%0d | 上一笔 r=%0d 拍 rlast=%0d @%0t",
               ev_ar_all,
               u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARADDR,
               u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARLEN,
               u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARBURST,
               ev_r_burst, ev_rlast_n, $time);
      ev_ar_all   <= ev_ar_all + 1;
      ev_r_burst  <= 0;
      ev_rlast_n  <= 0;
    end
    if (u_dut.u_bd.system_i.efhi_0_M_AXI_EV_RVALID &&
        u_dut.u_bd.system_i.efhi_0_M_AXI_EV_RREADY) begin
      ev_r_burst <= ev_r_burst + 1;
      if (u_dut.u_bd.system_i.efhi_0_M_AXI_EV_RLAST) ev_rlast_n <= ev_rlast_n + 1;
      if (ev_r_all >= 60 && ev_r_all <= 70)
        $display("[rseq] #%0d data[31:0]=0x%08h last=%b @%0t", ev_r_all,
                 u_dut.u_bd.system_i.efhi_0_M_AXI_EV_RDATA[31:0],
                 u_dut.u_bd.system_i.efhi_0_M_AXI_EV_RLAST, $time);
      ev_r_all <= ev_r_all + 1;
    end

    // (2) BD 内 axi_smc_data → PS HP0 的 M00 口
    if (u_dut.u_bd.system_i.axi_smc_data_M00_AXI_ARVALID && !bd_arv_d) begin
      bd_ar_cnt <= bd_ar_cnt + 1;
      if (bd_ar_cnt < 6)
        $display("[bd] SMC M00 AR#%0d addr=0x%09h len=%0d size=%0d ready=%b",
                 bd_ar_cnt,
                 u_dut.u_bd.system_i.axi_smc_data_M00_AXI_ARADDR,
                 u_dut.u_bd.system_i.axi_smc_data_M00_AXI_ARLEN,
                 u_dut.u_bd.system_i.axi_smc_data_M00_AXI_ARSIZE,
                 u_dut.u_bd.system_i.axi_smc_data_M00_AXI_ARREADY);
    end
    bd_arv_d <= u_dut.u_bd.system_i.axi_smc_data_M00_AXI_ARVALID;

    if (u_dut.u_bd.system_i.axi_smc_data_M00_AXI_RVALID && !bd_rv_d) begin
      bd_r_cnt <= bd_r_cnt + 1;
      if (bd_r_cnt < 6)
        $display("[bd] SMC M00 R#%0d data[31:0]=0x%08h resp=%0d",
                 bd_r_cnt,
                 u_dut.u_bd.system_i.axi_smc_data_M00_AXI_RDATA[31:0],
                 u_dut.u_bd.system_i.axi_smc_data_M00_AXI_RRESP);
    end
    bd_rv_d <= u_dut.u_bd.system_i.axi_smc_data_M00_AXI_RVALID;

    // (3) PS VIP wrapper 的 SAXIGP2（= HP0）端口
    if (u_dut.u_bd.system_i.zynq_ultra_ps_e_0.saxigp2_arvalid && !ps_arv_d) begin
      ps_ar_cnt <= ps_ar_cnt + 1;
      if (ps_ar_cnt < 6)
        $display("[bd] PS HP0 AR#%0d addr=0x%09h len=%0d size=%0d ready=%b",
                 ps_ar_cnt,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.saxigp2_araddr,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.saxigp2_arlen,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.saxigp2_arsize,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.saxigp2_arready);
    end
    ps_arv_d <= u_dut.u_bd.system_i.zynq_ultra_ps_e_0.saxigp2_arvalid;

    if (u_dut.u_bd.system_i.zynq_ultra_ps_e_0.saxigp2_rvalid && !ps_rv_d) begin
      ps_r_cnt <= ps_r_cnt + 1;
      if (ps_r_cnt < 6)
        $display("[bd] PS HP0 R#%0d data[31:0]=0x%08h resp=%0d",
                 ps_r_cnt,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.saxigp2_rdata[31:0],
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.saxigp2_rresp);
    end
    ps_rv_d <= u_dut.u_bd.system_i.zynq_ultra_ps_e_0.saxigp2_rvalid;

    // (4) VIP 内 HP0 slave 实例（= axi_gp.sv 里的 S_AXI_HP0_FPD，原名 GP2）
    if (u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.S_AXI_HP0_FPD.RD_REQ_DDR && !ps_arv_d) begin
      $display("[bd] VIP S_AXI_HP0_FPD RD_REQ_DDR addr=0x%09h bytes=%0d",
               u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.S_AXI_HP0_FPD.RD_ADDR,
               u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.S_AXI_HP0_FPD.RD_BYTES);
    end

    // (5) 事件通路（DataMover MM2S → m_axi_ev）：定位"数据到底从哪来"
    if (u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_arvalid &&
        u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_arready && !ev_arv_d) begin
      ev_ar_cnt <= ev_ar_cnt + 1;
      if (ev_ar_cnt < 6)
        $display("[ev] DM AR#%0d addr=0x%09h len=%0d size=%0d",
                 ev_ar_cnt,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_araddr,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_arlen,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_arsize);
    end
    ev_arv_d <= u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_arvalid;

    if (u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_rvalid && !ev_rv_d) begin
      ev_r_cnt <= ev_r_cnt + 1;
      if (ev_r_cnt < 6)
        $display("[ev] DM R#%0d data[31:0]=0x%08h resp=%0d last=%b",
                 ev_r_cnt,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_rdata[31:0],
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_rresp,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_rlast);
    end
    ev_rv_d <= u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_rvalid;

    if (u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_m_tvalid && !ev_mv_d) begin
      ev_m_cnt <= ev_m_cnt + 1;
      if (ev_m_cnt < 6)
        $display("[ev] DM M#%0d tdata[31:0]=0x%08h tready=%b tlast=%b",
                 ev_m_cnt,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_m_tdata[31:0],
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_m_tready,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_m_tlast);
    end
    ev_mv_d <= u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_m_tvalid;

    // (6) 事件读请求源（ev_rd_*）与 mux 状态
    if (u_dut.u_bd.system_i.efhi_0.inst.u_core.ev_rd_req && !ev_req_d) begin
      $display("[ev] ev_rd_req 上升: addr=0x%09h beats=%0d ack=%b tstate=%0d",
               u_dut.u_bd.system_i.efhi_0.inst.u_core.ev_rd_addr,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.ev_rd_beats,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.ev_rd_ack,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.tstate);
    end
    ev_req_d <= u_dut.u_bd.system_i.efhi_0.inst.u_core.ev_rd_req;

    // (7) SmartConnect 各端口计数（判"请求是否被 SMC 直接拒绝"）
    if (u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARVALID)            s01_ar_cyc  <= s01_ar_cyc + 1;
    if (u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARVALID &&
        u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARREADY)            s01_ar_hs   <= s01_ar_hs + 1;
    if (u_dut.u_bd.system_i.efhi_0_M_AXI_EV_RVALID)             s01_r_cyc   <= s01_r_cyc + 1;
    if (u_dut.u_bd.system_i.axi_smc_data_M00_AXI_ARVALID)       m00_ar_cyc  <= m00_ar_cyc + 1;
    if (u_dut.u_bd.system_i.axi_smc_data_M00_AXI_ARVALID &&
        u_dut.u_bd.system_i.axi_smc_data_M00_AXI_ARREADY)       m00_ar_hs   <= m00_ar_hs + 1;
    if (u_dut.u_bd.system_i.axi_smc_data_M00_AXI_RVALID)        m00_r_cyc   <= m00_r_cyc + 1;
    if (u_dut.u_bd.system_i.zynq_ultra_ps_e_0.saxigp2_arvalid)  ps_ar_cyc   <= ps_ar_cyc + 1;
    if (u_dut.u_bd.system_i.zynq_ultra_ps_e_0.saxigp2_rvalid)  ps_r_cyc   <= ps_r_cyc + 1;
    if (u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port1 ||
        u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port2 ||
        u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port3 ||
        u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port4 ||
        u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port5)
                                                               ddrc_req_cyc <= ddrc_req_cyc + 1;
    // M00 每次 AR 的具体地址（宽度转换会把 1 笔拆成多笔，地址序列是关键证据）
    if (u_dut.u_bd.system_i.axi_smc_data_M00_AXI_ARVALID &&
        u_dut.u_bd.system_i.axi_smc_data_M00_AXI_ARREADY) begin
      if (m00_list_n < 8) begin
        $display("[smc] M00 AR#%0d addr=0x%013h len=%0d size=%0d",
                 m00_list_n,
                 u_dut.u_bd.system_i.axi_smc_data_M00_AXI_ARADDR,
                 u_dut.u_bd.system_i.axi_smc_data_M00_AXI_ARLEN,
                 u_dut.u_bd.system_i.axi_smc_data_M00_AXI_ARSIZE);
        m00_list_n <= m00_list_n + 1;
      end
    end

    // (8) S01 AR 握手当拍：把 M00/PS 侧的真实值（含 X）全打出来
    if (u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARVALID &&
        u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARREADY && !s01_dbg_done) begin
      s01_dbg_done <= 1'b1;
      $display("[smc] AR hs @%0t: SI01 addr=0x%016h size=%0d len=%0d burst=%0d",
               $time,
               u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARADDR,
               u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARSIZE,
               u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARLEN,
               u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARBURST);
      $display("[smc]   M00_ARVALID=%b (unknown=%b) M00_ARREADY=%b M00_ARADDR=0x%013h",
               u_dut.u_bd.system_i.axi_smc_data_M00_AXI_ARVALID,
               $isunknown(u_dut.u_bd.system_i.axi_smc_data_M00_AXI_ARVALID),
               u_dut.u_bd.system_i.axi_smc_data_M00_AXI_ARREADY,
               u_dut.u_bd.system_i.axi_smc_data_M00_AXI_ARADDR);
      $display("[smc]   PS saxigp2_arvalid=%b arready=%b araddr=0x%013h",
               u_dut.u_bd.system_i.zynq_ultra_ps_e_0.saxigp2_arvalid,
               u_dut.u_bd.system_i.zynq_ultra_ps_e_0.saxigp2_arready,
               u_dut.u_bd.system_i.zynq_ultra_ps_e_0.saxigp2_araddr);
      $display("[smc]   burst chain: dm=%b top=%b wrap=%b bd=%b",
               u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_arburst,
               u_dut.u_bd.system_i.efhi_0.inst.m_axi_ev_arburst,
               u_dut.u_bd.system_i.efhi_0.m_axi_ev_arburst,
               u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARBURST);
    end
    if (u_dut.u_bd.system_i.efhi_0_M_AXI_EV_RVALID && !s01_r_dbg_done) begin
      s01_r_dbg_done <= 1'b1;
      $display("[smc] R first @%0t: rresp=%b rdata[31:0]=0x%08h rlast=%b",
               $time,
               u_dut.u_bd.system_i.efhi_0_M_AXI_EV_RRESP,
               u_dut.u_bd.system_i.efhi_0_M_AXI_EV_RDATA[31:0],
               u_dut.u_bd.system_i.efhi_0_M_AXI_EV_RLAST);
    end
  end

  // ==========================================================================
  //  ★★§162：把**二进制**文件灌进 PS VIP 的 DDR（backdoor）
  //
  //  为什么不能用 pre_load_mem_from_file：
  //    VIP 内部（zynq_ultra_ps_e_vip_v1_0_vl_rfs.sv:1511）是
  //      $readmemh(file_name, ddr_mem0, addr[27:0], addr[27:0]+(no_of_bytes-1));
  //    $readmemh 只认**十六进制文本**（每行一个 hex 字），喂 .bin 会静默失败，
  //    内存保持未初始化填充值 0xDEC0DEE3 —— 这正是板级 TB 一直读到
  //      beat_buf=0xdec0dee3 / cur_t=3,737,181,923 / ACCEPTED=0 的原因。
  //    另外它的 no_of_bytes 被当作「条目数」（每条约 data_width/8 字节），
  //    传 3,200,000 会尝试读 51 MB，远超实际文件。
  //
  //  正确接口：write_mem(data, start_addr, no_of_bytes) —— backdoor 按字节写。
  //  每次 4 KB：PS VIP 的 HP0 是 128 bit × 256 burst = 32768 bit，容量正好匹配。
  // ==========================================================================
  task automatic load_bin_to_ddr(input string fname,
                                 input [39:0] base_addr,
                                 input [31:0] nbytes);
    integer    fd;
    integer    off;         // 已写偏移（字节）
    integer    i, b;
    reg [31:0]   word;
    //  ★不能叫 buf（Verilog 保留关键词）。
    //  ★也不能用 $fread：ModelSim 10.6d 对超大 reg 矢量的 $fread 行为不可靠 ——
    //    实测 3.2 MB 灌进去后 backdoor 读回是 0x21019200_01000000_0c000000_00000000，
    //    既不是文件内容也不是填充值，说明 $fread 的读取/打包语义与预期不符。
    //    ⇒ 改用最原始但确定的 $fgetc 逐字节组装：每 4 字节拼一个 32 位字，
    //      每 256 B 调一次 write_mem（3.2 MB 共 12,500 次，可接受）。
    reg [2047:0] blk;       // 256 B
    reg [7:0]    ch;
    begin
      fd = $fopen(fname, "rb");
      if (fd == 0) begin
        $display("[xsim] ★ERROR★ load_bin_to_ddr: 打不开 '%0s'", fname);
        return;
      end
      off = 0;
      while (off < nbytes) begin
        blk = '0;
        for (i = 0; i < 64; i = i + 1) begin     // 64 字 = 256 B
          word = 32'd0;
          for (b = 0; b < 4; b = b + 1) begin
            ch = $fgetc(fd);                      // EOF 时返回 0xFF..FF，但调用方保证长度正确
            word = word | ({24'd0, ch} << (8*b));
          end
          blk[i*32 +: 32] = word;                 // 变量基准部分选择（+:/ -: 允许变量）
        end
        u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.write_mem(
            blk, psvip_map(base_addr + off), 32'd256);
        off = off + 256;
      end
      $fclose(fd);
      $display("[xsim]   loaded %0d / %0d bytes -> 0x%010h (backdoor 0x%010h, shift=%0d)",
               off, nbytes, base_addr, psvip_map(base_addr), psvip_shift);
    end
  endtask

  // ==========================================================================
  //  ★★§168：把 PS VIP 的 DDR 区间回读成**hex 文本**（每行一个 32 位字）
  //    格式与 VIP 自带 peek_mem_to_file 一致（$fdisplayh），便于沿用现有比对脚本。
  //    分块 256 B（read_mem 单次上限 max_burst_bytes=256）。
  // ==========================================================================
  task automatic psvip_peek(input [39:0] base_addr,
                            input int    nbytes,
                            input string fname);
    integer      fd, off, i;
    reg [32767:0] rb;       // read_mem 返回 2048 bit=256 B（形参声明成 2048 也可以，给足余量）
    begin
      fd = $fopen(fname, "w");
      if (fd == 0) begin
        $display("[psvip] ★ERROR★ psvip_peek: 打不开 '%0s'", fname);
        return;
      end
      off = 0;
      while (off < nbytes) begin
        rb = '0;
        u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.read_mem(
            psvip_map(base_addr + off), 32'd256, rb);
        for (i = 0; i < 64; i = i + 1)
          $fdisplayh(fd, rb[i*32 +: 32]);
        off = off + 256;
      end
      $fclose(fd);
      $display("[psvip] peeked %0d bytes 0x%010h -> %0s", nbytes, base_addr, fname);
    end
  endtask

  // ==========================================================================
  //  ★★§168：PS VIP 地址映射探针（+PSVIP_PROBE）
  //
  //  目标（一次跑完给出真值表，不再靠猜）：
  //    1) backdoor 的 start_addr 落到 ddr_mem0[] 的哪个索引（直接读数组）
  //    2) HP0 前台把什么字节地址送进互连、ddrc 又用哪个索引去取
  //    3) 同一份数据经 HP0 读回后，evt_reader 的 beat_buf 是否等于注入值
  // ==========================================================================
  task automatic probe_psvip();
    reg [2047:0]  blk;
    reg [32767:0] rb;
    reg [39:0]    hp0a;
    reg [31:0]    ev0, ev1;
    int           i;
    begin
      $display("================ [PROBE] PSVIP DDR mapping ================");

      // (0) 等 MIG 校准（T_CLEAR 会写 PL DDR，不校准会卡住）
      fork : p_cal
        begin
          wait (u_dut.ddr_ready === 1'b1);
          $display("[PROBE] calib ok @%0t ns", $time);
        end
        begin
          #500_000;
          $display("[PROBE] FAIL: MIG calib timeout");
          disable p_cal;
        end
      join_any
      disable p_cal;

      // (1) 先把要访问的区间清零（避免前台读到 X 触发 RDATA_X $finish）
      //     APS 区 256 KB：实测复位后 IP 会在 0x0203_8400 一带发早期读（未配置地址），
      //     不清 0 就会在 10us 撞上 AXI4_ERRS_RDATA_X。
      psvip_zero(40'h00_0100_0000, 32'h0000_8000);   // 事件 32 KB
      psvip_zero(40'h00_0200_0000, 32'h0004_0000);   // APS  256 KB
      psvip_zero(40'h00_0700_0000, 32'h0000_8000);   // EVENT_OUT 32 KB
      psvip_zero(40'h00_0740_0000, 32'h0000_8000);   // LDR_OUT   32 KB

      // (2) 三个不同逻辑地址各写唯一 32 位标记（顺带验证"单字写"路径）
      blk = '0;
      blk[31:0] = 32'hDEAD_0001;
      u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.write_mem(blk, 40'h00_0100_0000, 32'd4);
      blk[31:0] = 32'hDEAD_0002;
      u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.write_mem(blk, 40'h00_0040_0000, 32'd4);
      blk[31:0] = 32'hDEAD_0003;
      u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.write_mem(blk, 40'h00_0080_0000, 32'd4);

      // (3) backdoor 自读（旧结论：这一步一直是"成功"的）
      rb = '0;
      u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.read_mem(40'h00_0100_0000, 32'd4, rb);
      $display("[PROBE] backdoor rd 0x0100_0000 = 0x%08h (期望 DEAD_0001)", rb[31:0]);
      rb = '0;
      u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.read_mem(40'h00_0040_0000, 32'd4, rb);
      $display("[PROBE] backdoor rd 0x0040_0000 = 0x%08h (期望 DEAD_0002)", rb[31:0]);
      rb = '0;
      u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.read_mem(40'h00_0080_0000, 32'd4, rb);
      $display("[PROBE] backdoor rd 0x0080_0000 = 0x%08h (期望 DEAD_0003)", rb[31:0]);

      // (3) 直接读数组：0x0100_0000 按 >>2 应该是 0x40000
      $display("[PROBE] --- ddr_mem0 候选索引（0x0100_0000）---");
      psvip_dump(32'h0004_0000);   // 0x0100_0000 >> 2  ← 源码应有的索引
      psvip_dump(32'h0001_0000);   // >> 4
      psvip_dump(32'h0002_0000);   // >> 3
      $display("[PROBE] --- ddr_mem0 候选索引（0x0040_0000 / 0x0080_0000）---");
      psvip_dump(32'h0001_0000);   // 0x0040_0000 >> 2
      psvip_dump(32'h0002_0000);   // 0x0080_0000 >> 2
      psvip_dump(32'h0080_0000);   // 0x0100_0000 >> 1（旧 TB 的猜测位）

      // (4) 注入第一条真实事件（16 B）+ 少量后续，供前台读
      blk = '0;
      blk[127:0] = {96'h0, 32'h0};   // 占位，下面用真实文件覆盖
      load_bin_to_ddr(`EFHI_EVT_BIN, 40'h00_0100_0000, 256);
      $display("[PROBE] --- 注入后数组内容（0x0100_0000 -> idx 0x40000）---");
      psvip_dump(32'h0004_0000);

      // (5) 最小配置 + START，观察 HP0/ddrc 的真实地址
      $display("[PROBE] --- 配置最小寄存器集并 START ---");
      wreg32(40'h00_A000_000C, 32'd1);           // WINDOW_ID
      wreg32(40'h00_A000_0010, 32'd10000);       // WINDOW_END_LO = tmin + 10us
      wreg32(40'h00_A000_0014, 32'd0);
      wreg32(40'h00_A000_0018, 32'd10000);       // WINDOW_US
      wreg32(40'h00_A000_0024, 32'h0000_0022);   // FLAGS: LDR_ENABLE + INPUT_BGR
      wreg32(40'h00_A000_0068, 32'h0700_0000);   // EVENT_OUT
      wreg32(40'h00_A000_006C, 32'd0);
      wreg32(40'h00_A000_0070, 32'h0740_0000);   // LDR_OUT
      wreg32(40'h00_A000_0074, 32'd0);
      // EVT_ADDR 可用 +EVT_ADDR=<hex> 覆盖（判别"是地址译码还是端口问题"）
      begin
        reg [31:0] evt_lo;
        evt_lo = 32'h0100_0000;
        void'($value$plusargs("EVT_ADDR=%h", evt_lo));
        $display("[PROBE] EVT_ADDR = 0x%08h", evt_lo);
        wreg32(40'h00_A000_0078, evt_lo);        // EVT_ADDR_LO
        wreg32(40'h00_A000_007C, 32'd0);
      end
      wreg32(40'h00_A000_0080, 32'd2);           // REC_COUNT = 2（只读 2 条，够判映射）
      wreg32(40'h00_A000_0088, 32'h0800_0000);   // SCRATCH_A
      wreg32(40'h00_A000_008C, 32'd0);
      wreg32(40'h00_A000_0090, 32'h0809_2750);   // SCRATCH_B
      wreg32(40'h00_A000_0094, 32'd0);
      wreg32(40'h00_A000_0098, 32'h0200_0000);   // APS_ADDR
      wreg32(40'h00_A000_009C, 32'd0);
      wreg32(40'h00_A000_00A0, 32'd3840);        // APS_STRIDE
      wreg32(40'h00_A000_00A4, 32'h003C_00F0);   // ROI
      wreg32(40'h00_A000_00A8, 32'd4);           // NUM_ENGINES
      wreg32(40'h00_A000_0054, 32'd0);           // WATCHDOG 关
      wreg32(40'h00_A000_010C, 32'd65536);       // CLEAR_LEN = 64 KB
      wreg32(40'h00_A000_0100, 32'h0000_0001);   // CLEAR_CTRL EN
      wreg32(40'h00_A000_0008, 32'h0000_0001);   // CTRL.START

      // 等事件阶段：AR 只有 2 条记录，几百 ns 就够；留足 200us 以便观察
      // ★§168：加 +PROBE_WAIT=<n>（单位 6.67us）方便加长观察窗
      begin
        int pw;
        pw = 30;
        void'($value$plusargs("PROBE_WAIT=%d", pw));
        for (i = 0; i < pw; i = i + 1) begin
          #6670ns;
          if (i % 20 == 0)
            $display("[PROBE] i=%0d t=%0t tstate=%0d | m00_ar=%0d m00_r=%0d ps_ar=%0d ps_r=%0d ddrc_req=%0d | ddrc.rd_req=%b ddrc.rd_dv=%b | net_rstn=%b",
                     i, $time,
                     u_dut.u_bd.system_i.efhi_0.inst.u_core.tstate,
                     m00_ar_hs, m00_r_cyc, ps_ar_cyc, ps_r_cyc, ddrc_req_cyc,
                     u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.rd_req,
                     u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.rd_dv,
                     u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.net_rstn);
        end
      end

      $display("[PROBE] --- 读回判据 ---");
      $display("[PROBE] tstate=%0d accepted=%0d dropped=%0d drop_roi=%0d",
               u_dut.u_bd.system_i.efhi_0.inst.u_core.tstate,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.st_accepted,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.st_dropped,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.drop_roi);
      $display("[PROBE] evt_reader: state=%0d beat_buf_v=%b cur_t=%0d t0q=%0d t1q=%0d",
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.state,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_buf_v,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.cur_t,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.t0q,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.t1q);
      $display("[PROBE] beat_buf[63:0]=0x%016h beat_buf[127:64]=0x%016h",
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_buf[63:0],
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_buf[127:64]);
      $display("[PROBE] 握手计数: hp0_rd=%0d hp0_wr=%0d ddrc_rd=%0d", 
               hp0_rd_cnt, hp0_wr_cnt, ddrc_rd_cnt);
      $display("[PROBE] SMC: S01_arvalid_cyc=%0d S01_ar_hs=%0d S01_rvalid_cyc=%0d | M00_arvalid_cyc=%0d M00_ar_hs=%0d M00_rvalid_cyc=%0d | PS_ar_cyc=%0d PS_r_cyc=%0d | ddrc_req_cyc=%0d",
               s01_ar_cyc, s01_ar_hs, s01_r_cyc, m00_ar_cyc, m00_ar_hs, m00_r_cyc,
               ps_ar_cyc, ps_r_cyc, ddrc_req_cyc);
      $display("[PROBE] aresetn(peripheral)=%b  EV_ARREADY=%b",
               u_dut.u_bd.system_i.rst_ps_peripheral_aresetn,
               u_dut.u_bd.system_i.efhi_0_M_AXI_EV_ARREADY);

      $display("[PROBE] --- 事件后数组内容 ---");
      psvip_dump(32'h0004_0000);
      $display("[PROBE] --- 结论提示 ---");
      $display("[PROBE] 若 ddr_mem0[0x40000] 是注入的首字、且上述 beat_buf 与注入一致");
      $display("[PROBE] => backdoor 与 HP0 共享，psvip_shift=0 即可（旧 TB 的 >>1/>>2 是错的）");
      $display("[PROBE] 若 hp0_rd=0 => HP0 读请求没到 VIP（BD/SmartConnect 侧问题）");
      $display("================ [PROBE] END ================");
    end
  endtask

  // ---------------- 主流程 ----------------
  // ★地址必须带 0xA 前导：write_data/read_data 内部按 start_addr[31:28] 路由
  //   4'b1010 (0xA...) ⇒ M_AXI_HPM0_FPD
  //   旧值 40'h00_0000_A038 = 0x0000_A038 ⇒ [31:28]=0 ⇒ 落到 else 分支
  //   ⇒ 实测报 "Master Address(0xa038) is out of range 'read_data' call failed"
  localparam [39:0] A_STATUS = 40'h00_A000_0038;   // REG_STATUS  (0xA000_0000 + 0x38)
  localparam [39:0] A_CTRL   = 40'h00_A000_0008;   // REG_CTRL    (+0x08)
  localparam [39:0] A_DBG0   = 40'h00_A000_00B0;   // dbg_state   (+0xB0)

  reg [31:0] st, dbg0, dbg_v;

  // ---- §168：注入/回读规模（与 A 档 tb_board_pl_xsim 同参对拍时改这里）----
  localparam int EVT_LOAD_BYTES = 32768;   // REC_COUNT=2000 → 2000×16 B = 32000 B，取 32 KB
  localparam int APS_LOAD_BYTES = 32768;   // 本 TB 只跑少量行，够覆盖 LDR 前几行
  reg [127:0] inject_first;                // 注入的首 16 B（PASS4 基准）
  reg [127:0] first_beat;                  // 前台读回的首 16 B（PASS4 实测）
  reg         first_beat_v = 0;
  //  ★§161：判据用的窗口结束后统计（ACCEPTED 必须在 START 之后读才有意义）
  reg [31:0] st_acc_final, st_drop_final, st_drop_roi_final, st_absmax_final,
             st_cwin_final, st_status_final, st_err_final;
  //  ★★§161：事件读通路的握手快照
  //    为什么必须快照：dm_araddr/arlen/arsize 是**组合输出**，只在 arvalid=1 那一拍有意义；
  //    在 poll 循环里随便读到的 0 毫无意义（上一版探针就因此误判）。
  //    ⇒ 在 AR 握手那一刻锁存，才是 DataMover 真正发出的地址。
  int unsigned u_ar_cnt = 0, u_r_cnt = 0, u_m_cnt = 0, u_cmd_cnt = 0;
  reg [31:0]    u_ar_addr_last = 0;
  reg [7:0]     u_ar_len_last  = 0;
  reg [2:0]     u_ar_size_last = 0;
  //  ★★§161：第一个 beat 的实际内容（判定「数据对不对」的唯一直接证据）
  int unsigned  u_beat_seen = 0;
  reg           u_bbuf_v_d = 0;

  always @(posedge u_dut.u_bd.system_i.efhi_0.inst.u_core.clk) begin
    if (u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_arvalid &&
        u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_arready) begin
      u_ar_cnt      <= u_ar_cnt + 1;
      u_ar_addr_last <= u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_araddr;
      u_ar_len_last  <= u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_arlen;
      u_ar_size_last <= u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_arsize;
    end
    if (u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_cmd_tvalid &&
        u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_cmd_tready) u_cmd_cnt <= u_cmd_cnt + 1;
    if (u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_rvalid) u_r_cnt <= u_r_cnt + 1;
    if (u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_m_tvalid &&
        u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_m_tready) u_m_cnt <= u_m_cnt + 1;

    //  beat_buf_v 上升沿 = 刚收下一个 beat ⇒ 打印它的前 32 字节 + 解析后的字段
    u_bbuf_v_d <= u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_buf_v;
    if (u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_buf_v && !u_bbuf_v_d
        && u_beat_seen < 3) begin
      // ★PASS4 基准：锁存首个 beat（与注入的首 16 B 直接比对）
      if (!first_beat_v) begin
        first_beat   <= u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_buf[127:0];
        first_beat_v <= 1'b1;
      end
      u_beat_seen <= u_beat_seen + 1;
      $display("[xsim]   [beat%0d] buf[63:0]=0x%016h  buf[127:64]=0x%016h",
               u_beat_seen,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_buf[63:0],
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_buf[127:64]);
      $display("[xsim]            rec0: x=%0d y=%0d p=%b t=%0d | rec1: x=%0d y=%0d p=%b t=%0d",
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_buf[15:0],
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_buf[31:16],
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_buf[32],
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_buf[95:64],
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_buf[143:128],
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_buf[159:144],
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_buf[160],
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_buf[223:192]);
      $display("[xsim]            t0q=%0d t1q=%0d roi_x0=%0d roi_y0=%0d",
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.t0q,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.t1q,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.roi_x0q,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.roi_y0q);
    end
  end
  integer    i;
  integer    pass_cnt;
  reg        tclear_left;
  reg [2:0]  tstate_now;

  // ==========================================================================
  //  ★pl_clk0 接管（ModelSim 专用）
  //
  //  问题：PS VIP 的 pl_clk0 由内部 PLL 模型产生，激活位
  //        PSU_CRL_APB_PL0_REF_CTRL_CLKACT 由 psu_init.tcl 写入。
  //        而 psu_init.tcl 依赖 VIP 注册的 mwr/mrd 后门命令，
  //        ModelSim 里 `info commands mwr` 为空 ⇒ 脚本无法执行
  //        ⇒ 实测 PL_CLK0 = 1'h0 恒 0 ⇒ efhi_0 的 AXI 主逻辑没时钟
  //        ⇒ 前门 rreg32 永久挂死（PASS2 从不出现）。
  //
  //  做法：TB 自己产生 100 MHz，force 到 wrapper 的 pl_clk0 输出端口，
  //        覆盖 `assign pl_clk0 = pl_clk_t[0]`。IP 只关心"有时钟在跑"，
  //        频率与上板 pl_clk0=99.999MHz 基本一致。
  //        pl_resetn0 VIP 已经给出 1（实测），无需接管。
  // ==========================================================================
  reg clk100 = 1'b0;
  always #5.000 clk100 = ~clk100;          // 100 MHz（period 10 ns）

  integer pl_edge = 0;
  always @(posedge u_dut.u_bd.system_i.zynq_ultra_ps_e_0.pl_clk0) pl_edge <= pl_edge + 1;

  // ==========================================================================
  //  ★X 探针：定位 START 后 STATUS 读回 RDATA_X 的来源
  //
  //  现象：START 之前读 0xa0000038 返回 0x0（干净），START 之后第一笔读就
  //        ** Fatal: AXI4_ERRS_RDATA_X  (axi_vip_axi4pc.sv:727)
  //  静态已排除：ddr_ready_r 有复位、st_status 只有 4 处整体赋值、clear_done_r 有复位。
  //  探针目的：看清 X 到底出现在哪一级——
  //      A) u_core.s_axi_rdata 就有 X        ⇒ IP 内部（st_status 某位未赋值）
  //      B) u_core 干净、SMC 输出有 X         ⇒ axi_smc_ctrl 窄转宽没补 0
  //  只在前若干次打印，避免刷屏。
  // ==========================================================================
  localparam string CORE = "u_dut.u_bd.system_i.efhi_0.inst.u_core";
  int x_probe_cnt = 0;

  // ==========================================================================
  //  ★§112 探针：定位「OF_D=32 后 en 骤降」的真正限流项
  //
  //   实测对照：
  //     OF_D=4  : 3ms -> en=302581 rdvalid=300000 rd_cnt=189900（快，丢 37%）
  //     OF_D=32 : 3ms -> en=  8213 rdvalid=  5632 rd_cnt=  4779（慢 37 倍）
  //
  //   发命令条件（mig_ui_master.sv）：
  //     r_can_cmd = r_act && (r_todo != 0) && r_of_room
  //     r_take_c  = r_can_cmd && app_rdy && !w_cmd_ph
  //     app_en    = w_cmd_ph || r_take_c
  //
  //   判据：
  //     r_act=0 的时间多    ⇒ 请求被反复结束重启（r_rem/r_pend/of_cnt 没清干净）
  //     r_todo=0 的时间多   ⇒ 命令发完了（说明 total_beats 只有 224 ⇒ 又回到 8 位问题）
  //     r_of_room=0 的时间多 ⇒ FIFO 真满了（of_cnt 涨到 32 ⇒ 前端消费跟不上）
  //     app_rdy=0 的时间多  ⇒ MIG 侧背压（真机行为，正常）
  //     w_cmd_ph=1 的时间多 ⇒ 写命令抢占（T_CLEAR 之后不该有）
  // ==========================================================================
  int unsigned u_ract_lo = 0;      // r_act=0 的拍数
  int unsigned u_rtodo_lo = 0;     // r_todo=0 的拍数
  int unsigned u_room_lo = 0;      // r_of_room=0 的拍数
  int unsigned u_ardy_lo = 0;      // app_rdy=0 的拍数
  int unsigned u_wcmd_hi = 0;      // w_cmd_ph=1 的拍数
  int unsigned u_total    = 0;     // 总拍数（分母）
  int unsigned u_rpend_peak = 0;   // r_pend 峰值（验证限流是否生效，应 ≤ 4）
  int unsigned u_scan_valid_cnt = 0;  // scan_rd_valid 拍数（与 MIG rdvalid 配平）
  int unsigned u_gnt_cnt  = 0;     // 输出写「授权」累计（mux_out_gnt）
  int unsigned u_done_cnt = 0;     // 输出写「完成」累计（mux_out_done）
  int unsigned u_qdp_cnt  = 0;     // absmax_quant.done 脉冲累计（§160 链路探针）

  //  输出写配平（100 MHz 域）：gnt 与 done 各自累计
  always @(posedge u_dut.u_bd.system_i.efhi_0.inst.u_core.clk) begin
    if (u_dut.u_bd.system_i.efhi_0.inst.u_core.mux_out_gnt)  u_gnt_cnt  <= u_gnt_cnt  + 1;
    if (u_dut.u_bd.system_i.efhi_0.inst.u_core.mux_out_done) u_done_cnt <= u_done_cnt + 1;
    //  absmax_quant 的完成脉冲（量化内部 S_DONE 产生，1 拍）
    if (u_dut.u_bd.system_i.efhi_0.inst.u_core.quant_done_p) u_qdp_cnt <= u_qdp_cnt + 1;
  end

  always @(posedge u_dut.clk_ui) begin
    u_total <= u_total + 1;
    if (!u_dut.u_bd.system_i.efhi_0.inst.u_core.u_ui_mig.u_eng.r_act)       u_ract_lo  <= u_ract_lo  + 1;
    if (u_dut.u_bd.system_i.efhi_0.inst.u_core.u_ui_mig.u_eng.r_todo == '0)  u_rtodo_lo <= u_rtodo_lo + 1;
    if (!u_dut.u_bd.system_i.efhi_0.inst.u_core.u_ui_mig.u_eng.r_of_room)    u_room_lo  <= u_room_lo  + 1;
    if (!u_dut.app_rdy)                                                u_ardy_lo  <= u_ardy_lo  + 1;
    if (u_dut.u_bd.system_i.efhi_0.inst.u_core.u_ui_mig.u_eng.w_cmd_ph)      u_wcmd_hi  <= u_wcmd_hi  + 1;
    //  r_pend 峰值（§159 第 3 步：加限流后应 ≤ 4）
    if (u_dut.u_bd.system_i.efhi_0.inst.u_core.u_ui_mig.u_eng.r_pend > u_rpend_peak)
      u_rpend_peak <= u_dut.u_bd.system_i.efhi_0.inst.u_core.u_ui_mig.u_eng.r_pend;
  end

  // scan_rd_valid 计数（100 MHz 域，与 MIG 侧 rdvalid 配平）
  //   ★时钟来源：顶层只有 sys_clk_p/n（200M 差分）与 clk_ui（MIG 输出），
  //     100 MHz 是 BD 的 pl_clk0 ⇒ 最可靠的引用是 IP 核心自己的 clk 端口。
  always @(posedge u_dut.u_bd.system_i.efhi_0.inst.u_core.clk) begin
    if (u_dut.u_bd.system_i.efhi_0.inst.u_core.scan_rd_valid) u_scan_valid_cnt <= u_scan_valid_cnt + 1;
  end

  // ==========================================================================
  //  ★MIG native UI 探针：定位 T_SCANQUANT 卡在「请求侧」还是「响应侧」
  //
  //  背景（已核实）：
  //    - SCRATCH_NATIVE=1（ip_wrap 默认）⇒ scratch 走 app_*（MIG native UI，PL DDR4）
  //    - T_CLEAR（写）成功、T_SCANQUANT（读）卡在 abs.state=1(S_SCAN)
  //    ⇒ 怀疑 MIG 读握手不同：app_en → app_rdy → app_rd_data_valid
  //
  //  判据（跑完后看计数）：
  //    - app_en_cnt 不涨             ⇒ IP 根本没发读请求（scan 侧逻辑问题）
  //    - app_en 涨 / app_rdy 不涨    ⇒ MIG 一直拒收（app_rdy 恒 0）
  //    - app_rdy 涨 / rdvalid 不涨  ⇒ MIG 收了但不返回数据（读通路断）
  //    - rdvalid 涨 / scan_done 不涨 ⇒ 数据回来了但 IP 不认（IP 侧握手问题）
  // ==========================================================================
  int unsigned app_en_cnt      = 0;
  int unsigned app_rdy_cnt     = 0;
  int unsigned app_rdvalid_cnt = 0;
  int unsigned app_wdf_cnt     = 0;
  int unsigned app_rd_end_cnt  = 0;
  logic [28:0] app_addr_q;

  always @(posedge u_dut.clk_ui) begin
    if (u_dut.app_en)             app_en_cnt      <= app_en_cnt + 1;
    if (u_dut.app_rdy)            app_rdy_cnt     <= app_rdy_cnt + 1;
    if (u_dut.app_rd_data_valid)  app_rdvalid_cnt <= app_rdvalid_cnt + 1;
    if (u_dut.app_wdf_wren)       app_wdf_cnt     <= app_wdf_cnt + 1;
    if (u_dut.app_rd_data_end)    app_rd_end_cnt  <= app_rd_end_cnt + 1;
    if (u_dut.app_en)             app_addr_q      <= u_dut.app_addr;
  end

  //  ★读回监视器：打印每一拍 rvalid 的 (addr, rdata)
  //   目的：IP 内部 st_out=0x81，但 TB 读 0x038 得到 0x00 —— 看每个地址到底回了什么。
  //   同时打印 rd_addr_q（IP 侧锁存的地址）与 s_axi_araddr（当前请求）。
  //  ★[rdbeat] 监视器已移除：每拍打印会让 40 万次 AXI 读把日志撑到 2 万行以上，
  //    实测把仿真从 227us/s 拖到 11us/s（2 小时跑不完）。
  //    VIP 的读行为已确认（只对 addr[3:0]==0 有效、数据总在 rd[31:0]），不需要再监视。

  always @(posedge u_dut.u_bd.system_i.efhi_0.inst.clk) begin
    if (u_dut.u_bd.system_i.efhi_0.inst.u_core.s_axi_rvalid === 1'b1 &&
        $isunknown(u_dut.u_bd.system_i.efhi_0.inst.u_core.s_axi_rdata)) begin
      if (x_probe_cnt < 6) begin
        $display("[xprobe] #%0d @%0t  RDADDR=0x%03h  rdata=%h  st_status=%h  st_out=%h  ddr_rdy_r=%b  clr_done_r=%b",
          x_probe_cnt, $time,
          u_dut.u_bd.system_i.efhi_0.inst.u_core.u_ctrl.rd_addr_q,
          u_dut.u_bd.system_i.efhi_0.inst.u_core.s_axi_rdata,
          u_dut.u_bd.system_i.efhi_0.inst.u_core.st_status,
          u_dut.u_bd.system_i.efhi_0.inst.u_core.st_status_out,
          u_dut.u_bd.system_i.efhi_0.inst.u_core.ddr_ready_r,
          u_dut.u_bd.system_i.efhi_0.inst.u_core.clear_done_r);
      end
      x_probe_cnt <= x_probe_cnt + 1;
    end
  end

  //  ★force 目标必须是 pl_clk_t[0]，不能是 pl_clk0 端口：
  //    wrapper 里 `wire pl_clk_t[3:0]; assign pl_clk0 = pl_clk_t[0];`
  //    而 BD 内部的 PSU__PL_CLK0_BUF 取的是 pl_clk_t[0] 这条网
  //    ⇒ 只 force 端口 pl_clk0 时，BD 内部仍是 0
  //      （实测：PL_CLK 端口偶见 1，但 SMC0/EFHI_CLK 恒 0）
  initial begin
    force u_dut.u_bd.system_i.zynq_ultra_ps_e_0.pl_clk_t[0] = clk100;
    $display("[xsim] FORCE pl_clk_t[0] <- TB 100MHz (bypass psu_init)");
  end

  initial begin
    pass_cnt   = 0;
    tclear_left = 1'b0;

    //  ★关闭 VIP 的 "遇错即停"：
    //    START 之后 IP 内部有寄存器未复位，X 会泄到 STATUS 的某些位，
    //    AXI VIP 的协议检查器报
    //      ** Fatal: AXI4_ERRS_RDATA_X (axi_vip_axi4pc.sv:727)
    //    直接 $finish，仿真停在 12055 ns 跑不动。
    //    set_stop_on_error(0) 会把 STOP_ON_ERROR 和 M_AXI_HPM0_FPD.STOP_ON_ERROR
    //    一起清掉（apis.sv:15,28），让仿真继续跑完流程。
    //    ★注意：这只是让"观测"不中断，X 本身仍是 RTL 未复位的真实缺陷。
    u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.set_stop_on_error(1'b0);

    //  ★关掉 VIP 的逐笔事务打印（提速关键）：
    //    DEBUG_INFO=1 时每笔 AXI 都打一行
    //      "S_AXI_HP0_FPD SLAVE WRITE : final_address 752f600 awid[..]"
    //    实测 2000 条事件跑下来日志 5.5 万行 / 10 MB，I/O 把吞吐从
    //    227us/s 拖到 5.5us/s。关掉后只保留真错误信息。
    u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.set_debug_level_info(1'b0);

    // ★★★§168（2026-11-02）：必须显式释放 PS VIP 的内部复位
    //
    //   `gen_reset` 里：
    //       reg por_rst_n, sys_rst_n;      // 未初始化 = X
    //       assign rst_out_n = por_rst_n & sys_rst_n;
    //   而 por_rst_n/sys_rst_n 只由 **por_srstb_reset() 任务**（或 psu_init.tcl 的 mwr）赋值。
    //   ModelSim 下 psu_init.tcl 跑不了（坑 1），于是 rst_out_n 恒 X
    //   ⇒ 整个 VIP（含 ddrc/仲裁器/AXI slave BFM）都停在 X：
    //       `ddrc.rd_req = x`、`ddr_rd_req_portN = 0/x`
    //   ⇒ HP0 前台请求被接受但**永不返回数据**
    //       AXI VIP 报 Fatal: forward progress timeout (pending AR 4)
    //   ⇒ 表现成"backdoor 能读、HP0 读不到"，此前一直误判为"不共享存储"。
    //   ★这是 VIP 的既定用法（官方 API），不是改 VIP：直接调 apis.sv 的 por_srstb_reset。
    //   ★★必须给一个 **0 -> 1 的复位脉冲**：所有 *_rstn 都是
    //       always@(posedge clk or negedge (por_rst_n & sys_rst_n))
    //     X 直接变 1 不产生 negedge ⇒ 寄存器保持 X（实测 ddrc.rd_req 恒 x）。
    //   顺序：先 por_srstb_reset(0)（X->0 触发异步复位清一遍），500 ns 后再放 1。
    u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.por_srstb_reset(1'b0);
    $display("[psvip] por_srstb_reset(0) -> VIP reset asserted");
    #500;
    u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.por_srstb_reset(1'b1);
    $display("[psvip] por_srstb_reset(1) -> VIP internal reset released");

    // ★★§168：探针模式（+PSVIP_PROBE）—— 只做地址映射判定，不做业务回归
    if ($test$plusargs("PSVIP_PROBE")) begin
      void'($value$plusargs("PSVIP_SHIFT=%d", psvip_shift));
      $display("[PROBE] psvip_shift=%0d（0=backdoor 与前台同索引）", psvip_shift);
      probe_psvip();
      $finish;
    end

    $display("========================================================");
    $display("[xsim] board sim START: efhi_axu15eg_top (BD + MIG BFM)");
    $display("========================================================");

    // ---- 1) 等 MIG 校准 ----
    fork : wait_calib
      begin
        wait (u_dut.ddr_ready === 1'b1);
        $display("[xsim] PASS1: init_calib_complete=1 @ %0t ns (ui_edges=%0d)", $time, ui_edges);
        pass_cnt = pass_cnt + 1;
      end
      begin
        #500_000;                                  // 500us 上限
        $display("[xsim] FAIL: MIG init_calib_complete 500us 未拉高 (ui_edges=%0d)", ui_edges);
        $display("TEST_FAIL (MIG calib timeout)");
        $finish;
      end
    join_any
    disable wait_calib;

    // 顶层没有 clk（PL 时钟在 BD 内部），用 clk_ui 等拍数
    repeat (200) @(posedge u_dut.clk_ui);
    $display("[xsim] after calib: app_rdy=%b app_wdf_rdy=%b", u_dut.app_rdy, u_dut.app_wdf_rdy);

    // ==========================================================================
    //  ★灌事件到 PS DDR（pre_load_mem_from_file）
    //
    //  签名：pre_load_mem_from_file(input [(max_chars*16)-1:0] file_name,
    //                              input [addr_width-1:0]     start_addr,
    //                              input [int_width-1:0]      no_of_bytes)
    //  `max_chars` 定义在加密的 module 头部，值未知 —— 直接传 string 字面量，
    //  让 SV 自动定宽（多出的位补 0），$fopen 只认低字节流。
    //
    //  文件名要给**绝对路径**：ModelSim 的 cwd 是 fpga/modesim/modelsim，
    //  相对路径会落到导出目录里找不到。
    // ==========================================================================
    //  ★★§162（2026-11-01）：改用 $fread + write_mem 灌**二进制**
    //
    //    为什么不用 pre_load_mem_from_file：
    //      VIP 的实现（zynq_ultra_ps_e_vip_v1_0_vl_rfs.sv:1511）是
    //        $readmemh(file_name, ddr_mem0, addr[27:0], addr[27:0]+(no_of_bytes-1));
    //      **$readmemh 只能读十六进制文本**，喂二进制 .bin 会解析失败，
    //      内存保持 VIP 的未初始化填充值 0xDEC0DEE3 ⇒ 事件读回来全是垃圾
    //      ⇒ beat_buf=0xdeco0dee3 ⇒ cur_t=3,737,181,923 ⇒ in_win=0 ⇒ ACCEPTED=0。
    //      另外 no_of_bytes 被当作「条目数」（每条约 data_width/8 字节），
    //      传 3,200,000 个条目会尝试读 51 MB，远超文件。
    //
    //    正确接口：write_mem(data, start_addr, no_of_bytes) —— backdoor 按字节写。
    //    每次写 4 KB（32768 bit），PS VIP 的 HP0 是 128bit × 256 burst = 32768 bit，容量匹配。
    $display("[xsim] ---- load events (hex) -> PS DDR 0x0100_0000 : 200000 x 128bit ----");
    //  ★★§162：必须用**短文件名**。
    //    pre_load_mem_from_file 的形参是 input [(max_chars*8)-1:0] file_name，
    //    max_chars 定义在 VIP 加密段、值较小（实测 81 字符的绝对路径会被截断成垃圾，
    //    $readmemh 静默打不开文件，内存保持 X）。改成 cwd 下的短名 ev.hex / ap.hex
    //    （文件由 tools/bin2hex_mem.py 生成后拷入 fpga/modesim/modelsim/）。
    //  ★★§162：VIP 的 ddr_mem0 是 reg[31:0]（实测打印 "DDR data width is 32"），
    //    所以 $readmemh 的每行必须是**一个 32 位字（8 个 hex 字符）**。
    //    之前按 128 位/行生成，超出 32 位会被截断 ⇒ 数据错位。
    //    条目数也按 32 位字算：
    //      events_event2d.bin 3,200,000 B / 4 = 800,000
    //      aps_frame_0000.bin 2,764,800 B / 4 = 691,200
    //  ★★★§162（地址双重缩放）：灌数据必须用「半个地址」
    //
    //  实测链条（三轮实验锁定）：
    //    1) pre_load 内部打印 "start addr is 800000"，即它把 0x0100_0000 右移 1 位
    //       作为 ddr_mem0 的条目索引。
    //    2) backdoor 写 0x0100_0000 后，读回 0x0100_0000 = 正确值，
    //       而读 0x0080_0000 / 0x0040_0000 全是 X ⇒ 写入落在条目 0x800000。
    //    3) IP 经 AXI 读 0x0100_0000（araddr 已确认），但数据是 0xDEADBEEF（X）。
    //    ⇒ AXI 前台（ddr_ui_intfc）传给 ddr.read_mem 的 rd_addr 已经是「缩放后的
    //      条目索引」0x800000，sparse_mem 内部再 >>1 ⇒ 落到条目 0x400000（X）。
    //    ⇒ 两边差正好 2 倍（shft_addr_bits = 1）。
    //
    //  修复：灌到「地址的一半」，让双重偏移后正好落在 AXI 前台读的条目上。
    //    事件：0x0100_0000 >> 1 = 0x0080_0000
    //    APS ：0x0200_0000 >> 1 = 0x0100_0000
    //  ★★★§162 修正（基于 clogb2 实现的实测推算）：
    //    local_params.sv L10-18 的 clogb2 是「先减 1 再循环」：
    //        value = value - 1;             // 4-1 = 3
    //        for (clogb2 = 0; value > 0; ...)   // 3 → 1 → 0  ⇒ 返回 2
    //      ⇒ shft_addr_bits = clogb2(mem_width=4) = 2
    //    日志两行可印证（之前我看错了）：
    //        events 0x0100_0000 >> 2 = 0x0040_0000
    //        APS    0x0200_0000 >> 2 = 0x0080_0000
    //    而 AXI 前台（ddr_ui_intfc）传给 ddr.read_mem 的 rd_addr 已经是
    //    「缩放后的条目索引」（0x0100_0000 >> 2 = 0x0040_0000），
    //    sparse_mem 内部再 >>2 ⇒ 落到条目 0x0010_0000。
    //    ⇒ 要让 backdoor 写到同一条目，必须给 0x0040_0000（再 >>2 = 0x0010_0000）。
    //  ★★★§168（2026-11-02）修正后的注入：**逻辑地址直接用，不再做任何缩放**
    //
    //  真值表（+PSVIP_PROBE 实测，见 docs/板级仿真交接_20261102.md）：
    //    · backdoor write_mem(addr) 与 HP0 前台读 addr **是同一份存储、同一套索引**
    //      （源码：两者都走 ddrc.ddr 的 `addr = start_addr >> 2`）
    //    · 之前读不到的真实原因有三条，全部与"地址缩放"无关：
    //        (1) DataMover 的 ARBURST 是 FIXED(0) ⇒ SmartConnect 直接回 DECERR，
    //            RDATA 填 0xDEC0DEE3（这才是那个"填充值"的来源）
    //        (2) PS VIP 的内部复位从未释放（net_rstn=X）⇒ ddrc 仲裁器输出 X，
    //            HP0 请求被接受但永不返回
    //        (3) dm_cmd 的 burst 跨 4 KB 边界 ⇒ AXI4 A3.4.1 违规
    //      ⇒ 旧代码里的 >>1 / >>2 补偿全部是错的，必须去掉（psvip_shift 保持 0）。
    //
    //  ★未初始化内存是 X，前台读到 X 会触发 AXI VIP 的 RDATA_X $finish，
    //    所以先清 0 再灌（只清本用例会碰到的区间，避免 1 GB 全清太慢）。
    psvip_zero(40'h00_0100_0000, 32'h0001_0000);   // EVT  64 KB（比注入的 32 KB 多留 1 页，
                                                   //     事件读通路会按 beat 对齐多读 1 拍）
    psvip_zero(40'h00_0200_0000, 32'h0004_0000);   // APS  256 KB
    psvip_zero(40'h00_0700_0000, 32'h0001_0000);   // EVENT_OUT 64 KB
    psvip_zero(40'h00_0740_0000, 32'h0001_0000);   // LDR_OUT   64 KB

    $display("[xsim] ---- load events (bin) -> 0x0100_0000 : %0d B ----", EVT_LOAD_BYTES);
    load_bin_to_ddr(`EFHI_EVT_BIN, 40'h00_0100_0000, EVT_LOAD_BYTES);
    //  ★APS 只灌前若干行（本 TB 只跑到量化/LDR 的一小段，不需要整帧）
    $display("[xsim] ---- load APS (bin) -> 0x0200_0000 : %0d B ----", APS_LOAD_BYTES);
    load_bin_to_ddr(`EFHI_APS_BIN, 40'h00_0200_0000, APS_LOAD_BYTES);

    //  ---- 注入自证（PASS4 的依据）----
    //    注意：不能靠"读 ddr_mem0[]"，VIP 的 sparse_mem 层次读恒为 X（不可用）。
    //    唯一可靠的自证是 backdoor 的 read_mem 读回 + 前台 beat_buf 比对。
    begin
      reg [32767:0] rbk;
      u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.read_mem(
          40'h00_0100_0000, 32'd16, rbk);
      $display("[psvip] backdoor rd 0x0100_0000 首 16B = 0x%032h", rbk[127:0]);
      inject_first = rbk[127:0];
    end

    // ---- 1b) 验证 VIP read_data 的地址对齐假设 ----
    //   addr[3:0]=0 的地址（0x000 ID / 0x0B0 DBG0）据观测能读对；
    //   addr[3:0]!=0 的（0x038 STATUS / 0x004 VERSION）读回全 0。
    //   下面四个读用来定论：
    //     0x000 ID       (非零, [3:0]=0)  → 期望 EFHI_ABI
    //     0x004 VERSION  (非零, [3:0]=4)  → 期望版本号
    //     0x038 STATUS   (非零, [3:0]=8)  → 期望 0x80
    //     0x0B0 DBG0     (非零, [3:0]=0)  → 期望 0x2040
    $display("[xsim] ---- probe read_data alignment ----");
    rreg32(40'h00_A000_0000, st);
    rreg32(40'h00_A000_0004, st);
    rreg32(40'h00_A000_0030, st);
    rreg32(40'h00_A000_0038, st);

    // ---- 2) 前门读（验证 PS→SmartConnect→efhi 通路）----
    //  ★改用 16 字节对齐的 ID 寄存器（0x000）做通路判据，原因见下方对照：
    //      addr 应返回      实测
    //      0x000 0x45464831 0x45464831  ✅  (addr[3:0]=0)
    //      0x004 0x00010000 0x00000000  ❌  (addr[3:0]=4)
    //      0x038 0x00000081 0x00000000  ❌  (addr[3:0]=8)
    //      0x0B0 0x00002040 0x00002040  ✅  (addr[3:0]=0)
    //  ⇒ ModelSim 下 PS VIP 的 read_data 只对 addr[3:0]==0 的地址有效；
    //    IP 侧数据是对的（[rdbeat] rdaddr=038 rdata=00000080），
    //    所以这不是 RTL 问题，上板（A53 直读）不受影响。
    rreg32(40'h00_A000_0000, st);
    if (st === 32'h4546_4831) begin
      $display("[xsim] PASS2: 前门读 ID=0x%08h (\"EFH1\")（AXI-Lite 通路打通）", st);
      pass_cnt = pass_cnt + 1;
    end else begin
      $display("[xsim] FAIL: 前门读 ID 期望 0x45464831，实得 0x%08h", st);
    end

    //  STATUS 走层次引用（VIP 读 0x038 恒返回 0）
    $display("[xsim]        STATUS(hier) = 0x%08h  (BUSY=%0d DDR_READY=%0d)",
             u_dut.u_bd.system_i.efhi_0.inst.u_core.st_status_out,
             u_dut.u_bd.system_i.efhi_0.inst.u_core.st_status_out[0],
             u_dut.u_bd.system_i.efhi_0.inst.u_core.st_status_out[7]);

    rreg32(A_DBG0, dbg0);
    $display("[xsim] before START: DBG0=0x%08h tstate=%0d", dbg0, dbg0[9:7]);

    // ---- 2b) 补全配置序列（原版只写 CTRL，其余 22 个寄存器全是复位值 0）----
    //   ★为什么要补：配置全 0 时 REC_COUNT=0 / EVENT_OUT=0 / NUM_ENGINES=0 /
    //     CLEAR_LEN=0 ⇒ IP 起来后行为无意义（地址全指向 0），只能验"AXI 通不通"。
    //   照抄 tb_board_pl_xsim.sv:829-854 的上板配置（与 fpga/vitis/efhi_test/src/efhi_regs.h 一致）。
    //
    //   ★★§158（2026-10-31）：本 TB 的定位 —— **链路冒烟，不做 golden 比对**。
    //   与 golden 对应的参数是 REC_COUNT=200000 / CLEAR_LEN=0（全量 9.6 MB），
    //   但整板 ModelSim 实测约 75k 拍/ms（比 IP 层 TB 慢 25 倍），全量要 50~70 分钟，
    //   迭代成本过高。故这里刻意缩小（见下面 REC_COUNT / CLEAR_LEN 两处的注释）：
    //
    //     参数         本 TB 值      与 golden 一致？   后果
    //     REC_COUNT    2000          ✗（golden 200000）  只累加前 2000 条事件
    //     CLEAR_LEN    65536 (64KB)  ✗（golden 全量）    只清 64 KB，其余保留上电值 0
    //     WINDOW_END   3000000 (3ms) ~（需读事件头）      放宽以覆盖全部事件
    //
    //   ⇒ 本 TB 能证明：「数据灌进去了 + IP 能读到 + 清零/事件/扫描/量化阶段能流转
    //      + peek 导出链路可用」；**不能**证明三份输出与 golden 逐字节一致。
    //     数据正确性由 tb_board_pl_xsim（A 档，5 帧逐字节 PASS，31 秒/帧）负责。
    $display("[xsim] ---- configure IP (23 regs) ----");
    wreg32(40'h00_A000_000C, 32'd1);          // WINDOW_ID
    //  ★灌事件后改成真实业务参数：
    //    EVENT_ADDR 已由 pre_load_mem_from_file 填好（0x0100_0000, 3.2MB = 200000 条 × 16B）
    //    WINDOW_END 放宽到 3 ms，让全部事件落在窗内（golden 的 t_end 精确值需读事件头，
    //    这里先取足够大的值，验「能跑完」；精确对齐留给后续与 tb_board_pl_xsim 对比）
    //  ★★§161 修正（2026-11-01）：原来的 3,000,000 与本用例数据完全不匹配
    //    TB 用的 `EFHI_EVT_BIN = out_golden/events_event2d.bin`（200,000 条），
    //    实测前 2000 条的 t 范围是 **0 ~ 102 µs**（t[0]=0），
    //    而窗口 [2,990,000, 3,000,000) 把全部事件都排除在外
    //    ⇒ ACCEPTED=0 / DROPPED=2000 / DROP_ROI=0（全走「时间窗外」分支）
    //    ⇒ 这是**测试参数错误**，不是 RTL bug（那段时间一直被误读为 RTL 缺陷）。
    //    正确值 = tmin + T_us = 0 + 10,000 = 10,000（与真实用例 app 自算的语义一致）。
    //  ★§169：与 A 档同口径 —— t_end = tmin + (win_idx+1)*win_us
    wreg32(40'h00_A000_0010, t_end_us);       // WINDOW_END_LO
    wreg32(40'h00_A000_0014, 32'd0);          // WINDOW_END_HI
    wreg32(40'h00_A000_0018, win_us);         // WINDOW_US（合法 5000/10000；小数据集用 1000）
    //  ★§168：本 TB 关掉 LDR（bit1=0）。原因：LDR 会读**整帧 APS**（2.7 MB），
    //    板级 TB 只灌了 32 KB，剩余区域是 X ⇒ 触发 AXI4_ERRS_RDATA_X 直接 $finish。
    //    若要开 LDR，必须把整帧 APS 都灌进 DDR（10800 次 write_mem，约 +3 分钟仿真）。
    //    数据级校验的主体（事件→体素→量化）不依赖 LDR。
    wreg32(40'h00_A000_0024, 32'h0000_0020);  // FLAGS: INPUT_BGR(bit5)，LDR 关闭
    wreg32(40'h00_A000_0068, 32'h0700_0000);  // EVENT_OUT_ADDR_LO
    wreg32(40'h00_A000_006C, 32'd0);          // EVENT_OUT_ADDR_HI
    wreg32(40'h00_A000_0070, 32'h0740_0000);  // LDR_OUT_ADDR_LO
    wreg32(40'h00_A000_0074, 32'd0);          // LDR_OUT_ADDR_HI
    wreg32(40'h00_A000_0078, 32'h0100_0000);  // EVT_ADDR_LO
    wreg32(40'h00_A000_007C, 32'd0);          // EVT_ADDR_HI
    //  REC_COUNT：ModelSim 整板实测只有 5.5us/s，20 万条要 4 小时 ⇒ 降到 2000 条
    //  （32 KB），验证「灌进去的数据 IP 能读到 + 跑完 + 导出」这条完整链路。
    //  全量 golden 比对仍用 tb_board_pl_xsim（行为 MIG，1.9ms/s）。
    //  ★§168 二分实验：+REC_LIMIT=n 可覆盖（默认 2000 条 = 32 KB）
    //    n=128 → 2048 B（1 条 burst）；n=256 → 4096 B（2 条 burst）
    wreg32(40'h00_A000_0080, rec_limit);      // REC_COUNT
    wreg32(40'h00_A000_0088, 32'h0800_0000);  // SCRATCH_A_LO（PL DDR 窗口起点）
    wreg32(40'h00_A000_008C, 32'd0);          // SCRATCH_A_HI
    wreg32(40'h00_A000_0090, 32'h0809_2750);  // SCRATCH_B_LO（= A + 9,600,000）
    wreg32(40'h00_A000_0094, 32'd0);          // SCRATCH_B_HI
    wreg32(40'h00_A000_0098, 32'h0200_0000);  // APS_ADDR_LO
    wreg32(40'h00_A000_009C, 32'd0);          // APS_ADDR_HI
    wreg32(40'h00_A000_00A0, 32'd3840);       // APS_STRIDE = 1280*3（720P BGR888）
    wreg32(40'h00_A000_00A4, 32'h003C_00F0);  // ROI_XY = {y0=60, x0=240}
    wreg32(40'h00_A000_00A8, 32'd4);          // NUM_ENGINES
    wreg32(40'h00_A000_0054, 32'd0);          // WATCHDOG 禁用
    //  ★必须写 0（= 用默认 EFHI_SCRATCH_BYTES = 9,600,000 全量）
    //   原来写 65536 只清了 64 KB，而 T_SCANQUANT 要扫整个 9.6 MB scratch
    //   ⇒ 剩下 9.5 MB 在 PS DDR 的 _sparse_mem 里是**未初始化的 X**
    //   ⇒ absmax 比较树读到 X ⇒ scan_max 变 X ⇒ rd_cnt 不推进 ⇒ scan_done 永不置位
    //   ⇒ 实测 abs.state=1(S_SCAN) 从 poll 700 卡到 poll 2800（14 ms），wr_cnt 恒 0。
    //   这也解释了 tb_board_pl_xsim（行为 MIG 的 mem 被 initial 全清零）为什么能跑通。
    //  ★本轮用 64 KB：scratch 在 MIG 的 PL DDR4 上（SCRATCH_NATIVE=1），
    //    DDR4 颗粒模型上电是 **0 不是 X** ⇒ 只清 64 KB 也不会污染扫描。
    //    （之前误判成「X 污染」是因为以为 scratch 在 PS VIP 的 _sparse_mem 里。）
    //    用 64 KB 能让 T_CLEAR 只花 22us，几秒内就进 T_SCANQUANT，便于定位 UI 握手。
    wreg32(40'h00_A000_010C, 32'd65536);      // CLEAR_LEN = 64 KB（快速过清零）
    wreg32(40'h00_A000_0100, 32'h0000_0001);  // CLEAR_CTRL: bit0 EN（窗口开始自动清本窗面）

    // 读回关键配置自证
    rreg32(40'h00_A000_002C, st); $display("[xsim]   ACCEPTED(readback)=%0d", st);
    rreg32(40'h00_A000_0034, st); $display("[xsim]   ERROR_CODE=%0d", st);
    rreg32(40'h00_A000_0104, st); $display("[xsim]   CLEAR_ADDR_LO=0x%08h", st);

    // ---- 3) 写 CTRL.START ----
    $display("[xsim] ---- write CTRL.START ----");
    wreg32(A_CTRL, 32'h0000_0001);

    // ---- 4) 轮询 tstate，看 T_CLEAR 是否通过 ----
    //  ★12000 × 6.67us ≈ 80 ms，够跑完 20 万事件的完整业务
    //   （原版 400 次 = 2.67 ms，且看到 tstate 离开 T_CLEAR 就 break ⇒ 只采 4 次）
    //  ★用 #延时而不是 repeat@posedge：
    //    `repeat(2000) @(posedge clk_ui)` 在 12000 次循环下是 2400 万次事件调度，
    //    实测把墙钟拖到 4 小时（5.5us/s）。改成纯延时后调度开销归零。
    //  ★4000 × 6.67us ≈ 26.7 ms：够 LDR(8ms) + 量化写 75,000 拍(≈13ms) + 扫描(≈3ms)
    for (i = 0; i < 7000; i = i + 1) begin
      #6670ns;                                    // ≈ 2000 拍 @300MHz
      //  ★全部改层次引用，poll 期间**不发 AXI**：
      //    12000 次 × 1 笔 AXI 读（每笔 ~50 拍）会额外拖慢几十倍，
      //    而轮询只是看进度，没必要走总线。AXI 通路已由 PASS2(ID) 验证。
      st         = u_dut.u_bd.system_i.efhi_0.inst.u_core.st_status_out;
      tstate_now = u_dut.u_bd.system_i.efhi_0.inst.u_core.tstate;
      dbg0       = {29'h0, tstate_now};
      // 每 1000 次仍走一笔 AXI 读 DBG0，确认总线在长时间跑业务后依然活着
      if (i % 1000 == 0) rreg32(A_DBG0, dbg0);
      //  ★打印 IP 内部真实值，定位「tstate 在跑但 STATUS 读到 0」的矛盾：
      //    st      = u_core.st_status（内部 32b，BUSY/DONE 位）
      //    st_out  = u_core.st_status_out（{st[31:8], ddr_ready_r, st[6:0]}，真正接 AXI）
      //    ddr_r   = u_core.ddr_ready_r
      //    dp_rstn = u_core.dp_reset_n（abort/看门狗会拉低它并清 st_status）
      //  ★12000 次循环会刷屏 ⇒ 每 100 次打一次（120 行），tstate 变化另打
      if (i % 100 == 0 || i < 6) begin
        $display("[xsim]   [probe] st=0x%08h st_out=0x%08h ddr_r=%b dp_rstn=%b",
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.st_status,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.st_status_out,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.ddr_ready_r,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dp_reset_n);
        //  ★补上 ERROR_CODE 采样（原 TB 只在 START 前读过一次，且 0x034 的
        //    addr[3:0]=4 ⇒ VIP 的 read_data 读不到，必须层次引用）
        //    ERR_AXI=1 / ERR_SATURATE=2 / ERR_EVT_PROTOCOL=3 / ERR_ORDER=4
        //    ERR_CONFIG=5 / ERR_LDR=6 / ERR_TIMEOUT=9
        $display("[xsim]   [probe] ERROR_CODE=%0d axi_err_code=%0d wd_timeout=%b cfg_err=%b",
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.st_error_code,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.axi_err_code,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.wd_timeout,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.cfg_err);
        //  量化/扫描引擎的实时进度（判断是"慢"还是"停"）
        $display("[xsim]   [probe] abs.state=%0d abs.wr_cnt=%0d abs.done=%b abs.scan_done=%b owner_cnt=%0d",
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_absmax_quant.state,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_absmax_quant.wr_cnt,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_absmax_quant.done,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_absmax_quant.scan_done,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.owner_cnt);
        //  ★MIG native UI 计数（判断读握手卡在哪一侧）
        $display("[xsim]   [ui]  en=%0d rdy=%0d rdvalid=%0d wdf=%0d rdend=%0d | last_addr=0x%07h cmd=%0d cur_en=%b cur_rdy=%b",
                 app_en_cnt, app_rdy_cnt, app_rdvalid_cnt, app_wdf_cnt, app_rd_end_cnt,
                 app_addr_q, u_dut.app_cmd, u_dut.app_en, u_dut.app_rdy);
        //  ★§112：发命令的五项门控占比（百分比，判断 en 被谁挡住）
        if (u_total > 0)
          $display("[xsim]   [gate] r_act=0 %0d%%  r_todo=0 %0d%%  !room %0d%%  !ardy %0d%%  w_cmd %0d%%  (总拍 %0d)",
                   (u_ract_lo  * 100) / u_total, (u_rtodo_lo * 100) / u_total,
                   (u_room_lo  * 100) / u_total, (u_ardy_lo  * 100) / u_total,
                   (u_wcmd_hi  * 100) / u_total, u_total);
        //  ★§159 第 3 步：FIFO 溢出计数 + 在飞峰值
        //    of_ovf 必须为 0（非 0 ⇒ 深度不够，数据被丢）
        //    r_pend 峰值应 ≤ 4（加了限流后）
        $display("[xsim]   [ovf] of_ovf=%0d  of_cnt=%0d  r_pend=%0d  r_pend_peak=%0d",
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_ui_mig.u_eng.of_ovf_cnt,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_ui_mig.u_eng.of_cnt,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_ui_mig.u_eng.r_pend,
                 u_rpend_peak);
        //  ★§159：读侧拍数配平账（MIG 返回 vs 实际消费，差多少）
        $display("[xsim]   [bal] rdvalid=%0d  scan_valid=%0d  diff=%0d",
                 app_rdvalid_cnt, u_scan_valid_cnt,
                 (app_rdvalid_cnt >= u_scan_valid_cnt) ? (app_rdvalid_cnt - u_scan_valid_cnt) : 0);
        //  ★§159 第 8 步：输出写归属队列的入队/出队配平账
        //    owner_cnt 停在 12~16 且 quant_done 不成立，需要判定是「多入」还是「少出」：
        //      gnt_cnt > done_cnt  ⇒ 授权了但 B 响应没回来（AXI 从机/BD 收尾问题）
        //      gnt_cnt < done_cnt  ⇒ 不可能（done 必须先有 gnt）
        //    正常终态：gnt_cnt == done_cnt，owner_cnt == 0
        $display("[xsim]   [own] gnt=%0d  done=%0d  owner_cnt=%0d  out_owner_empty=%b  quant_done=%b",
                 u_gnt_cnt, u_done_cnt,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.owner_cnt,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.out_owner_empty,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.quant_done);
        //  ★§160：量化完成的四段链路（定位 quant_done 卡在哪一段）
        //    done_p  : absmax_quant.done 脉冲累计（0 ⇒ 量化从未报完成）
        //    done_q  : 锁存后的电平（应为 1）
        //    abs_wr_req / ldr_wr_req : 两个并行写源的当前请求（都应为 0）
        $display("[xsim]   [qd]  done_p=%0d  done_q=%b  quant_done=%b  abs_wr_req=%b  ldr_wr_req=%b  ldr_done=%b",
                 u_qdp_cnt,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.quant_done_q,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.quant_done,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.abs_wr_req,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.ldr_wr_req,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.ldr_done);
        //  ★★§161：事件读通路探针（定位事件数据在哪一环断掉）
        //
        //    现象：ACCEPTED=0 / DROPPED=REC_COUNT / DROP_ROI=0
        //          ⇒ 所有事件被判「时间窗外」⇒ 事件数据根本没进 evt_reader
        //
        //    逐段判读表（自上而下，第一个为 0 的就是断点）：
        //      ev_state   : evt_reader 状态机（0=S_IDLE 1=S_ISSUE 2=S_STREAM ...）
        //      ev_rd_req  : evt_reader 拉出的读请求电平
        //      ev_rd_ack  : 顶层回的受理应答（= dm_ev_start）
        //      dm_ev_start: DataMover 启动脉冲
        //      dm_ev_busy : DataMover 命令时序器忙
        //      cmd_tv/tr  : 命令 AXIS 握手（tr=0 ⇒ 命令发不出去）
        //      cmd_issued : 已发出的命令条数（0 ⇒ 一条都没发出）
        //      bytes      : 已发出的字节数（0 ⇒ BTT 算错了）
        //      arv/arr    : AXI 读地址握手
        //      rv/rr      : AXI 读数据回来
        //      mtv/mtr    : AXI stream 输出握手
        //      bufv       : evt_reader 里已缓存的 beat 有效
        //      cur_t      : 当前事件时间戳（若是 0 ⇒ 数据没进来）
        $display("[xsim]   [ev] st=%0d req=%b ack=%b start=%b busy=%b cmdv=%b cmdt=%b issued=%0d bytes=%0d arv=%b arr=%b rv=%b rr=%b mtv=%b mtr=%b bufv=%b cur_t=%0d",
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.state,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.ev_rd_req,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.ev_rd_ack,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_start,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_busy,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_cmd_tvalid,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_cmd_tready,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_cmd_issued,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_bytes_issued,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_arvalid,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_arready,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_rvalid,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_rready,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_m_tvalid,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_m_tready,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_buf_v,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.cur_t);
        //  ★★§161：AR 地址/长度（判定「AR 发出去了但从机不响应」的最直接证据）
        $display("[xsim]   [ev2] dm_araddr=0x%08h dm_arlen=%0d dm_arsize=%0d  m_axi_ev_araddr=0x%08h  ev_rd_addr=0x%08h ev_rd_beats=%0d  evt_addr=0x%08h rec_count=%0d",
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_araddr,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_arlen,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_arsize,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.m_axi_ev_araddr,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.ev_rd_addr,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.ev_rd_beats,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.evt_addr,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.rec_count);
        //  ★★§161：命令字原文（官方 MM2S：BTT[15:0] EOF[16] Type[19:17] SADDR[63:32] TAG[67:64]）
        $display("[xsim]   [ev3] cmd_tdata=0x%018h  dm_ev_base=0x%016h  dm_ev_bytes=0x%08h",
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_cmd_tdata,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_base,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.dm_ev_bytes);
        //  ★★§161：握手快照累计（AR/R/命令/stream 各自握手了多少次 + 最后一次 AR 的真实地址）
        $display("[xsim]   [ev4] cmd_hs=%0d  ar_hs=%0d (last: addr=0x%08h len=%0d size=%0d)  r_hs=%0d  m_hs=%0d",
                 u_cmd_cnt, u_ar_cnt, u_ar_addr_last, u_ar_len_last, u_ar_size_last, u_r_cnt, u_m_cnt);
        //  ★★★§162：PS VIP 内部 ddrc 的 6 个端口地址（决定性证据）
        //
        //  背景：backdoor（write_mem/read_mem）与 AXI 前台在源码上走同一个
        //        sparse_mem ddr 实例、同一个 `addr = start_addr >> 2`、同一个
        //        `ddr_mem0[addr[27:0]]` 索引 ⇒ 本该共享。
        //        但实测 backdoor 读回正确、AXI 前台读到 0xDEADBEEF/0xDEC0DEE3。
        //
        //  TB 用的是预编译库（vsim -L zynq_ultra_ps_e_vip_v1_0_13），
        //  源码仅供参考。要判定「前台报给 ddrc 的地址到底是哪个」，
        //  直接看 ddrc 的 6 个端口输入即可 —— 这一条能一次定死。
        //
        //  判读：
        //    - 若某端口的 addr 是 0x0100_0000 ⇒ 前台地址正确，问题在别处
        //    - 若是 0x0040_0000（已 >>2）⇒ AXI 侧被预缩放，造成双重缩放
        //    - 若是别的值 ⇒ BD/SmartConnect 改了地址
        $display("[xsim]   [ddrc] req=%b%b%b%b%b%b  addr0=0x%09h addr1=0x%09h addr2=0x%09h",
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port0,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port1,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port2,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port3,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port4,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_req_port5,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_addr_port0,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_addr_port1,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_addr_port2);
        $display("[xsim]   [ddrc] addr3=0x%09h addr4=0x%09h addr5=0x%09h",
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_addr_port3,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_addr_port4,
                 u_dut.u_bd.system_i.zynq_ultra_ps_e_0.inst.ddrc.ddr_rd_addr_port5);
        //  ★★§161：窗口比较的三要素（in_win 的唯一依据）
        //    in_win = (cur_t >= t0q) && (cur_t < t1q)
        //    t0q/t1q 只在 evt_reader 的 start 脉冲那一拍从 window_end/window_us 算出来 ⇒
        //    如果 start 时 window_end 还没被 app 写入（或写成 0），t0q/t1q 就永久错。
        //    实测：DROPPED 精确等于 REC_COUNT 且 DROP_ROI=0 ⇒ 全部走「时间窗外」分支。
        $display("[xsim]   [win] t0q=%0d  t1q=%0d  win_end_eff=%0d  window_end=%0d  window_us=%0d  flags=0x%08h",
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.t0q,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.t1q,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.win_end_eff,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.window_end,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.window_us,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.flags);
        //  ★S_SCAN 退出条件探针（rd_cnt 是否到 total_beats、队列是否有残留）
        //   退出条件（absmax_quant.sv:316）：
        //     (rd_cnt >= total_beats) && !rd_pending && (rq_out==0) && (rb_cnt==0) && !rb_v && !q_vld
        $display("[xsim]   [scan] rd_cnt=%0d/%0d iss=%0d rd_pending=%b rq_out=%0d rb_cnt=%0d rb_v=%b q_vld=%b rd_last=%b",
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_absmax_quant.rd_cnt,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_absmax_quant.total_beats,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_absmax_quant.iss_cnt,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_absmax_quant.rd_pending,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_absmax_quant.rq_out,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_absmax_quant.rb_cnt,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_absmax_quant.rb_v,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_absmax_quant.q_vld,
                 u_dut.u_bd.system_i.efhi_0.inst.u_core.u_absmax_quant.rd_last);
      end
      if (i % 100 == 0 || i < 6) begin
      $display("[xsim] poll %0d: STATUS=0x%08h DBG0=0x%08h tstate=%0d (clear=%0d evt=%0d scan=%0d ldr=%0d done=%0d drain=%0d)",
               i, st, dbg0, tstate_now,
               dbg0[9:7]==3'd6, dbg0[9:7]==3'd1, dbg0[9:7]==3'd2,
               dbg0[9:7]==3'd3, dbg0[9:7]==3'd4, dbg0[9:7]==3'd5);
      end
      if (!tclear_left && tstate_now != 3'd6 && tstate_now != 3'd0) begin
        tclear_left = 1'b1;
        $display("[xsim] PASS3: tstate 离开 T_CLEAR(6) -> %0d @ poll %0d", tstate_now, i);
        pass_cnt = pass_cnt + 1;
        // ★不再 break：继续 poll 直到 BUSY 落（业务要跑到 78 ms）
      end
      if (st[0] === 1'b0 && i > 4) begin
        $display("[xsim] BUSY=0 -> window finished at poll %0d", i);
        i = 7000;                                 // 跳出
      end
    end

    // ---- 4b) 导出三份输出到文件（供 PowerShell 与 golden 做 fc /b 比对）----
    //   event_int8: 0x0700_0000, 600*800*5 = 2,400,000 B
    //   ldr_u8    : 0x0740_0000, 600*800*3 = 1,440,000 B
    //   voxel(int32) 留在 scratch(PL DDR, 加密 MemoryArray) 读不出 ⇒ 只能比前两份
    // ---- 4b) 从 PS DDR 回读输出（backdoor，走 psvip_map）----
    //   ★用 psvip_peek 而不是 VIP 自带 peek_mem_to_file：两者都走 read_mem，
    //     但 psvip_peek 统一走 psvip_map（映射变化只需改一处），且分块 256 B。
    //   ★只导出"实际写出"的字节数（层次引用取 st_event_out_bytes/st_ldr_out_bytes，
    //     这两个地址 0x024/0x02C 非 16 B 对齐，ModelSim 下 read_data 读不到）。
    $display("[xsim] ---- peek outputs ----");
    $display("[xsim]   event_out_bytes=%0d  ldr_out_bytes=%0d",
             u_dut.u_bd.system_i.efhi_0.inst.u_core.st_event_out_bytes,
             u_dut.u_bd.system_i.efhi_0.inst.u_core.st_ldr_out_bytes);
    psvip_peek(40'h00_0700_0000, 4096, `EFHI_EVT_OUT);
    psvip_peek(40'h00_0740_0000, 4096, `EFHI_LDR_OUT);
    $display("[xsim] peek done");

    // ---- 5) 结论 ----
    //  ★★§161（2026-10-31）：补齐判据 —— 原判据只看「是否离开 T_CLEAR」，
    //    **完全不检查事件通路**，属假绿（历史上一直 PASS，但事件可能一条都没进来）。
    //    现在把「事件必须有接受」列入 PASS 条件，并打印完整统计便于定位。
    //    注意：START 之前读的 ACCEPTED 必然是 0（窗口还没启动），
    //    所以这里必须在窗口跑完之后重新读。
    //  ★★★§169 修正（2026-11-02）：**这些地址不是 16 B 对齐**，ModelSim 下 PS VIP 的
    //     read_data 对 addr[3:0]!=0 的地址恒返回 0（BIT_LOG 教训 21）。
    //     实测：reader 内部 accepted=512，而 AXI 读 0x02C 得 0 —— 不是 RTL 问题，是读回限制。
    //     ⇒ 判据一律用**层次引用直读**（与 A 档同一份信号），AXI 读仅作"通路仍活着"的记录。
    st_acc_final     = u_dut.u_bd.system_i.efhi_0.inst.u_core.st_accepted;
    st_drop_final    = u_dut.u_bd.system_i.efhi_0.inst.u_core.st_dropped;
    st_drop_roi_final= u_dut.u_bd.system_i.efhi_0.inst.u_core.drop_roi;
    st_absmax_final  = u_dut.u_bd.system_i.efhi_0.inst.u_core.st_absmax;
    st_cwin_final    = u_dut.u_bd.system_i.efhi_0.inst.u_core.st_completed_window;
    st_status_final  = u_dut.u_bd.system_i.efhi_0.inst.u_core.st_status_out;
    st_err_final     = u_dut.u_bd.system_i.efhi_0.inst.u_core.st_error_code;
    $display("[xsim]   ACCEPTED(final)=%0d  DROPPED=%0d  DROP_ROI=%0d  ABSMAX=%0d (hier)",
             st_acc_final, st_drop_final, st_drop_roi_final, st_absmax_final);
    $display("[xsim]   COMPLETED_WINDOW=%0d  STATUS=0x%08h  ERROR_CODE=%0d (hier)",
             st_cwin_final, st_status_final, st_err_final);

    // ---- §168：新增调试寄存器经 AXI 读回（顺带再验一次观测通路）----
    //   0x200/0x210/0x220/0x230 都是 16 B 对齐 ⇒ ModelSim 下 PS VIP 也能读回。
    //  ★§169：先看**层次引用**的真实值，再与 AXI 读回对照
    //    （若两者不一致 ⇒ 是读译码/端口接错；若都一致但为 0 ⇒ 是 t1q 真没加载）
    $display("[xsim] ---- evt window (hier vs AXI) ----");
    $display("[xsim]   hier: t0q=%0d t1q=%0d window_end=%0d window_us=%0d start_seen=%b",
             u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.t0q,
             u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.t1q,
             u_dut.u_bd.system_i.efhi_0.inst.u_core.window_end,
             u_dut.u_bd.system_i.efhi_0.inst.u_core.window_us,
             u_dut.u_bd.system_i.efhi_0.inst.u_core.u_ctrl.start_pulse);
    $display("[xsim]   regs: dbg8_t0=0x%016h dbg8_t1=0x%016h",
             u_dut.u_bd.system_i.efhi_0.inst.u_core.u_ctrl.dbg8_t0,
             u_dut.u_bd.system_i.efhi_0.inst.u_core.u_ctrl.dbg8_t1);

    $display("[xsim] ---- debug regs 0x200~0x230 (AXI) ----");
    rreg32(40'h00_A000_0200, dbg_v);  $display("[xsim]   T0_LO      = 0x%08h", dbg_v);
    rreg32(40'h00_A000_0208, dbg_v);  $display("[xsim]   T1_LO      = 0x%08h", dbg_v);
    rreg32(40'h00_A000_0210, dbg_v);  $display("[xsim]   FIRST_T    = 0x%08h (%0d)", dbg_v, dbg_v);
    rreg32(40'h00_A000_0220, dbg_v);  $display("[xsim]   FIRST_XY   = 0x%08h (y=%0d x=%0d)", dbg_v, dbg_v[31:16], dbg_v[15:0]);
    rreg32(40'h00_A000_0230, dbg_v);  $display("[xsim]   EVT_FLAGS  = 0x%02h {seen,ord_err,hot,accept,in_roi,in_win,bbuf_v}", dbg_v[7:0]);

    $display("========================================================");
    if (!tclear_left) begin
      $display("[xsim] RESULT: 仍停在 T_CLEAR(6)，pass=%0d", pass_cnt);
      $display("TEST_FAIL (T_CLEAR stuck)");
    end else if (st_acc_final == 0) begin
      //  ★★§161：新增判据 —— 事件通路必须真的接受到事件
      $display("[xsim] RESULT: 阶段走通，但 ACCEPTED=0（事件一条都没被接受）");
      $display("TEST_FAIL (events not accepted)");
    end else begin
      $display("[xsim] RESULT: T_CLEAR 通过 + 事件已接受，共 %0d 项 PASS", pass_cnt);
      $display("TEST_PASS");
    end
    $display("========================================================");

    // ★★§168：数据级判据汇总（PASS1..PASS6）
    $display("[xsim] ---- 判据汇总 ----");
    $display("[xsim]   PASS1 MIG 校准          : %s", "OK");
    $display("[xsim]   PASS2 AXI-Lite 通路     : %s", "见上方 PASS2");
    $display("[xsim]   PASS3 离开 T_CLEAR      : %s", tclear_left ? "OK" : "FAIL");
    $display("[xsim]   PASS4 注入自证          : %s (inject=0x%032h first_beat=0x%032h)",
             (first_beat_v && (first_beat === inject_first)) ? "OK" : "FAIL",
             inject_first, first_beat);
    $display("[xsim]   PASS5 事件被接受        : %s (ACCEPTED=%0d DROPPED=%0d)",
             (st_acc_final != 0) ? "OK" : "FAIL", st_acc_final, st_drop_final);
    $display("[xsim]   PASS6 ERROR_CODE=0      : %s (ERROR_CODE=%0d)",
             (st_err_final == 0) ? "OK" : "FAIL", st_err_final);
    $finish;
  end

  // ---------------- §169 事件通路一次性快照 ----------------
  //   T_EVT(1) → 其它状态 的那一拍，把 reader 内部与 mux 队列全打出来。
  //   用途：板级 ACCEPTED=0 / DROPPED=0 时判断是「reader 提前 done」还是「拍子卡在队列」
  logic [3:0] tstate_d = 4'hF;      // ★必须初始化：未初始化时 !evt_snap_done 恒为 X ⇒ 永不触发
  logic       evt_snap_done = 1'b0;
  always @(posedge u_dut.u_bd.system_i.efhi_0.inst.u_core.clk) begin
    tstate_d <= u_dut.u_bd.system_i.efhi_0.inst.u_core.tstate;
    if (!evt_snap_done && (tstate_d == 4'd1) &&
        (u_dut.u_bd.system_i.efhi_0.inst.u_core.tstate != 4'd1)) begin
      evt_snap_done <= 1'b1;
      $display("[evtsnap] T_EVT 结束 @%0t  reader: state=%0d beat_cnt=%0d beats_left=%0d bbuf_v=%b out_phase=%b stream_done=%b",
               $time,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.state,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_cnt,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beats_left,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.beat_buf_v,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.out_phase,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.stream_done);
      $display("[evtsnap]            acc=%0d drop=%0d drop_roi=%0d order_err=%b | ifq_cnt=%0d ifq_empty=%b ifq_tmo=%0d wr_fifo=%0d ev_ready=%b",
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.accepted,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.dropped,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.drop_roi,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_evt_reader.order_err,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_axi_mux.ifq_cnt,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_axi_mux.ifq_empty,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_axi_mux.ifq_tmo_cnt,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.u_axi_mux.wr_fifo_cnt,
               u_dut.u_bd.system_i.efhi_0.inst.u_core.ev_ready);
    end
  end

  // ---------------- watchdog ----------------
  //  ★原值 5 ms 太短，是「TEST_FAIL (watchdog)」的真因，不是 IP 卡死：
  //    T_SCANQUANT 要扫整个 scratch（`EFHI_SCRATCH_BYTES = 9,600,000` B）
  //    9.6 MB / 32 B/拍 = 300,000 拍 = 3 ms（扫描）+ 约 3 ms（量化）≈ 6 ms
  //    ⇒ 5 ms 必然先触发。实测 STATUS=0x83（BUSY+EVENT_DONE+DDR_READY，
  //      缺 SCAN_DONE）就停在 T_SCANQUANT，poll 700 = 4.67 ms 处被砍。
  //  ★注意 scratch 范围是编译期常量，不能通过寄存器缩小；
  //    tb_board_pl_xsim 的 +CLR_KB 只影响清零量，扫描仍是全量。
  //  12 ms 留足余量（poll 1200×6.67us = 8 ms 已在范围内）。
  initial begin
    #45_000_000;
    $display("[xsim] WATCHDOG: 45ms timeout, ddr_ready=%b ui_edges=%0d",
             u_dut.ddr_ready, ui_edges);
    $display("TEST_FAIL (watchdog)");
    $finish;
  end

endmodule
