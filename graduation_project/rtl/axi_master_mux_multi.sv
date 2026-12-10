// ============================================================================
// axi_master_mux_multi —— 多通道仲裁 + AXI4 主口（P1：读写双状态机并行版）
//
//   与 axi_master_mux（串行版）**端口完全一致**，可直接替换实例。
//   核心改动：读通道（AR/R）与写通道（AW/W/B）由两个独立状态机驱动，
//             二者在 AXI 上本属独立通道 → 同拍可各自推进（读写并行）。
//
//   读机 rd_st：仲裁 SC > EV > SCAN > APS
//       - SC  ：单 beat × 2（lo/hi 独立事务，4KB 不跨；字节通道按地址对齐）
//       - EV  ：段长 1 beat（段间必须可让出，否则事件阶段死锁——实测教训）
//       - SCAN/APS：长 burst（取到 4KB 界）
//   写机 wr_st：仲裁 SC（RMW 写回）> OUT（量化/LDR 输出）
//       - 两者均为单 beat 事务；写机串行等 B（bready 恒 1），保证 B 归属明确
//
//   跨机交接（RMW 原子序）：
//       读机完成 SC 读 → sc_rd_val(1拍) + sc_wr_pending=1
//       引擎下一拍更新 sc_wdata_* → 写机发 AW/W(lo) → B → AW/W(hi) → B
//       → sc_done + sc_wr_pending=0 + sc_busy=0（读机在 sc_busy 期间不接新 SC）
//
//   约束（不可违反，均来自实测）：
//       1) EV 段长 1 beat；2) SC 4KB 不跨；3) 窄传输字节通道对齐；4) EV 背压由 rready 承载
// ============================================================================
`include "efhi_preprocess_defs.svh"

module axi_master_mux_multi #(
  // ★WP5：1 = scratch 类（CLEAR 先行，SC 后续）走 MIG local bus（ui_* 拍接口）；0 = 全走 AXI
  parameter bit USE_NATIVE_PL = 1'b0,
  // ★★2026-10-28 多笔在飞：SC 通道队列深度。
  //   第 1 步只引入基础设施（`sc_go` 仍要求 `!sc_busy` ⇒ 行为等价单槽，逐拍不变）；
  //   第 2 步把 `sc_go` 的门控从 `!sc_busy` 放开到 `!sc_full`，才真正多笔在飞。
  parameter int SC_Q_D = 4,
  parameter int ADDR_W = 64,
  parameter int DATA_W = 256,
  parameter int ID_W   = 4,
  parameter int NUM_ENGINES = 4          // A2：SC 通道按引擎分路（每引擎一路写数据/选择）
)(
  input  logic clk,
  input  logic reset_n,

  // ---------------- 事件读（来自 evt_reader）
  input  logic              ev_rd_req,
  output logic              ev_rd_ack,   // ★WP2：受理应答（1 拍脉冲）——evt_reader 保持请求电平直到它
  input  logic [ADDR_W-1:0] ev_rd_addr,
  input  logic [31:0]       ev_rd_beats,
  output logic [DATA_W-1:0] ev_rd_data,
  output logic              ev_rd_valid,
  output logic              ev_rd_last,
  input  logic              ev_rd_ready,

  // ---------------- scratch 读改写（多引擎汇聚）
  input  logic              sc_req,
  input  logic [1:0]        sc_req_tag,        // A1：请求来源标识（引擎号低 2 位），随完成回送
  input  logic [ADDR_W-1:0] sc_addr,
  input  logic [NUM_ENGINES*32-1:0] sc_wdata_lo,   // A2：每引擎一路（按 sc_tag_q 取）
  input  logic [NUM_ENGINES*32-1:0] sc_wdata_hi,
  input  logic [NUM_ENGINES*2-1:0]  sc_word_sel,
  output logic [31:0]       sc_rdata_lo,
  output logic [31:0]       sc_rdata_hi,
  output logic              sc_rd_val,
  output logic              sc_done,
  output logic              sc_gnt,
  output logic [1:0]        sc_rd_val_tag,     // A1：读数据有效对应的来源
  output logic [1:0]        sc_done_tag,       // A1：完成对应的来源

  // ---------------- 扫描读（absmax_quant 两遍扫描）
  input  logic              scan_rd_req,
  output logic              scan_rd_ack,   // ★ 受理应答（1 拍脉冲）：告诉 ABS"这笔已收下"
  input  logic [ADDR_W-1:0] scan_rd_addr,
  input  logic [31:0]       scan_rd_beats,
  output logic [DATA_W-1:0] scan_rd_data,
  output logic              scan_rd_valid,
  output logic              scan_rd_last,

  // ---------------- APS 行读（来自 ldr_path）
  input  logic              aps_rd_req,
  input  logic [ADDR_W-1:0] aps_rd_addr,
  input  logic [15:0]       aps_rd_bytes,
  output logic [DATA_W-1:0] aps_rd_data,
  output logic              aps_rd_valid,
  output logic              aps_rd_last,

  // ---------------- 输出写（量化结果 / LDR / ★WP1 scratch 清零）
  input  logic              out_wr_req,
  input  logic [ADDR_W-1:0] out_wr_addr,
  input  logic [DATA_W-1:0] out_wr_data,
  input  logic [DATA_W/8-1:0] out_wr_strb,
  // ★ WP1（清零）：本笔写的**总拍数**（1 = 现有单拍行为；>1 = 多拍 burst）
  //   为什么需要多拍：清零 9.6 MB 若按 32 B/笔 = 30 万笔；真板 B 延迟 149~2047 拍、
  //   写 FIFO 只有 16 笔在飞 ⇒ 单笔写吞吐 ≈ 16 笔/B延迟 ⇒ 真板上要 ~37 ms（还不够快）。
  //   改成 4 KB burst（128 拍/笔，2344 笔）后，事务开销可忽略，实际由 DDR 写带宽决定（~6 ms）。
  input  logic [7:0]        out_wr_beats,
  // ★ WP1：1 = "全零写"模式（数据恒 0、strb 恒 1），仅多拍清零使用；0 = 数据由 out_wr_data 给
  input  logic              out_wr_zero,
  output logic              out_wr_gnt,
  output logic              out_wr_done,

  // ---------------- AXI4 主口（读机驱动 AR/R，写机驱动 AW/W/B）
  output logic [ID_W-1:0]         m_axi_awid,
  output logic [ADDR_W-1:0]       m_axi_awaddr,
  output logic [7:0]              m_axi_awlen,
  output logic [2:0]              m_axi_awsize,
  output logic [1:0]              m_axi_awburst,
  output logic                    m_axi_awvalid,
  input  logic                    m_axi_awready,
  output logic [DATA_W-1:0]       m_axi_wdata,
  output logic [DATA_W/8-1:0]     m_axi_wstrb,
  output logic                    m_axi_wlast,
  output logic                    m_axi_wvalid,
  input  logic                    m_axi_wready,
  input  logic [ID_W-1:0]         m_axi_bid,
  input  logic [1:0]              m_axi_bresp,
  input  logic                    m_axi_bvalid,
  output logic                    m_axi_bready,
  output logic [ID_W-1:0]         m_axi_arid,
  output logic [ADDR_W-1:0]       m_axi_araddr,
  output logic [7:0]              m_axi_arlen,
  output logic [2:0]              m_axi_arsize,
  output logic [1:0]              m_axi_arburst,
  output logic                    m_axi_arvalid,
  input  logic                    m_axi_arready,
  input  logic [ID_W-1:0]         m_axi_rid,
  input  logic [DATA_W-1:0]       m_axi_rdata,
  input  logic [1:0]              m_axi_rresp,
  input  logic                    m_axi_rlast,
  input  logic                    m_axi_rvalid,
  output logic                    m_axi_rready,

  output logic [31:0] outstanding_cnt,
  output logic [3:0]  axi_err_code,
  output logic [31:0] axi_err_sub,    // [7:0] 孤儿B  [15:8] BRESP错  [23:16] RRESP错
  output logic [63:0] axi_err_addr,   // 首错地址
  output logic [2:0]  axi_err_info,   // [0]写/读 [1]B/R [2]valid
  output logic [255:0] axi_err_log,   // 前 8 笔错误地址（低 32 位 × 8）
  output logic [31:0]  axi_err_meta,  // {err_n, 8×2bit 方向}

  // ---------------- ★WP5 native 出口（PL DDR local bus，直连 mig_ui_master）
  //   设计见台账 §23：**按 kind 路由**（SC/SCAN/CLEAR → native；EV/APS/OUT → AXI），
  //   不需要地址译码。当前阶段只把端口开出来并**静态置零**（USE_NATIVE_PL=0），
  //   因此对既有行为完全中性；下一步在 g_native 里接入真实的拍级收发。
  output logic              ui_rd_req,
  output logic [ADDR_W-1:0] ui_rd_addr,
  //  ★§159 第 1 步：读拍数 8 -> 20（传整笔余量而非单段长度，见下方 ui_rd_beats 赋值处）
  output logic [19:0]       ui_rd_beats,
  input  logic              ui_rd_ack,
  input  logic [DATA_W-1:0] ui_rd_data,
  input  logic              ui_rd_valid,
  input  logic              ui_rd_last,
  output logic              ui_rd_ready,
  output logic              ui_wr_req,
  output logic [ADDR_W-1:0] ui_wr_addr,
  output logic [7:0]        ui_wr_beats,
  output logic              ui_wr_valid,
  input  logic              ui_wr_ack,
  output logic [DATA_W-1:0] ui_wr_data,
  output logic [DATA_W/8-1:0] ui_wr_strb,
  output logic              ui_wr_last,
  input  logic              ui_wr_ready,
  input  logic              ui_wr_commit
);
  localparam int BEAT_BYTES = DATA_W/8;

  localparam logic [2:0] K_EV = 3'd0, K_SCAN = 3'd1, K_APS = 3'd2, K_SC = 3'd3;

  assign m_axi_awid    = '0;
  assign m_axi_arid    = '0;
  assign m_axi_awburst = 2'b01;
  assign m_axi_arburst = 2'b01;
  assign m_axi_bready  = 1'b1;              // 写机串行等 B，恒接收

  // ==========================================================================
  //  读机（rd_st）
  // ==========================================================================
  typedef enum logic [1:0] { R_IDLE, R_AR, R_DATA } rd_st_e;
  rd_st_e rd_st;

  logic [63:0] rd_addr_q;
  logic [31:0] rd_rem_q;                    // 本请求剩余 beat（跨段保留）
  logic [2:0]  rd_kind_q;
  logic        rd_active;
  logic        sc_req_seen;                 // SC 请求已接受（电平去重）
  // ★ 2026-10-23（WP0）：SCAN 请求也必须做电平去重。
  //   根因：SCAN 分支的受理条件只有 `scan_rd_req && !rd_active`，而 `rd_active` 在
  //   **AR 发出时**就被清掉（当整笔请求一段发完时，rd_rem_q 归零 ⇒ rd_active=0）。
  //   于是请求方（absmax_quant 用 req_hold 电平；自检 TB 也保持电平）在第一拍数据回来前
  //   仍拉高 scan_rd_req ⇒ 读机在 R_IDLE 再次受理**同一笔** ⇒ 多发一次 AR、多压一个
  //   IFQ 条目（该条目永远等不到数据 ⇒ 永久残留 ⇒ ifq_empty 恒 0 ⇒ SC/EV/APS 全部拿不到
  //   授权 ⇒ 自检 TB 8 项 FAIL 的总根因）。
  //   修法：与 SC 同样的电平去重标志（受理即置位，请求撤销即清零），ack 与受理同源。
  logic        scan_req_seen;               // SCAN 请求已接受（电平去重）
  // ★多笔在飞：tag 改为队列存储；`sc_tag_q` 在 :345 区声明为「队首」的 wire 别名
  logic [1:0]  sc_tag_mem [0:SC_Q_D-1];     // A1：每笔 SC 事务的来源 tag（入队时锁存）

  // ---- A2-2b（①在途 FIFO）：AR 入队 / rlast 出队 ---------------------------------
  //   本点只把"当前 burst 的归属"从 rd_kind_q/sc_rd_active 换成在途队首（等价替换，
  //   AR/R 结构不动）⇒ 基线应逐位不变；这是后续"放开多笔在飞"的地基。
  localparam int IFQ_D = 16;                // 必须与 4 位指针（0..15）对齐，避免索引越界
  logic [2:0]  ifq_kind [0:IFQ_D-1];
  logic [1:0]  ifq_tag  [0:IFQ_D-1];
  //  ★§159 第 2 步：IFQ 记账位宽 9 -> 19
  //    第 1 步实测（en=406,518 而 rd_cnt=1,280）证明：native 模式下一次请求覆盖整笔
  //    （300,000 拍），但 IFQ 仍按"一段"(≤129 拍) 记账 ⇒ 收满 129 拍就出队
  //    ⇒ 剩下 299,871 拍没有条目 ⇒ scan_rd_valid 停发 ⇒ 丢 99.7%。
  //    19 位 = 524,288 拍，覆盖 300,000 拍（SC/SC-hi 的 1~2 拍也兼容）。
  logic [18:0] ifq_beats[0:IFQ_D-1];
  logic [8:0]  ifq_coflo[0:IFQ_D-1];        // ③-1：SC 字节通道上下文（beat0 的 lane×8）
  logic [8:0]  ifq_cofhi[0:IFQ_D-1];        //        beat1（hi）的 lane×8
  logic        ifq_lastreq[0:IFQ_D-1];
  logic [3:0]  ifq_wp, ifq_rp, ifq_cnt;
  // ---- IFQ 兜底与自证计数（WP0）----------------------------------------------------
  //   目的：条目一旦滞留（从设备对某笔 AR 既不返数据也不回 rlast），
  //   ifq_empty 会永久为 0 ⇒ 读通道彻底堵死（SC/EV/APS 全拿不到授权）。
  //   兜底：队首 IFQ_TMO 拍内无任何 R 数据流入 ⇒ 强制丢弃该条目并计数（把"死锁"降级为"可观测的丢事务"）。
  //   计数：ifq_tmo_cnt（饱和）经 dbg4_state 暴露，上板可直接看出是否发生过强制出队。
  //   ★ 超时取值 16384 拍（≈164 µs @100 MHz）：必须显著大于真机最坏读延迟
  //     （实测真板 B/读延迟最坏 ~2047 拍，8 倍余量），否则会误丢合法条目。
  localparam int unsigned IFQ_TMO = 16384;     // 拍
  logic [14:0]  ifq_age;                      // 队首条目"无数据流入"的持续拍数
  logic [6:0]   ifq_tmo_cnt;                  // 强制出队次数（饱和计数，调试用）
  wire         ifq_empty = (ifq_cnt == 4'd0);
  wire  [2:0]  ifq_hkind  = ifq_kind[ifq_rp];
  wire  [1:0]  ifq_htag   = ifq_tag[ifq_rp];
  wire  [18:0] ifq_hbeats = ifq_beats[ifq_rp];   // ★§159：9 -> 19
  wire  [8:0]  ifq_hoflo  = ifq_coflo[ifq_rp];
  wire  [8:0]  ifq_hofhi  = ifq_cofhi[ifq_rp];
  wire         ifq_hlast  = ifq_lastreq[ifq_rp];

  // 4KB 不跨的分段长度
  function automatic logic [7:0] seg_len_4kb(input logic [63:0] addr, input logic [31:0] want);
    logic [13:0] bytes_to_4kb;
    logic [15:0] max_beats, n;
    begin
      bytes_to_4kb = 14'h1000 - addr[11:0];
      max_beats    = bytes_to_4kb / 16'(BEAT_BYTES);
      if (max_beats == 0) max_beats = 16'd1;
      n = (want > 32'(max_beats)) ? max_beats : want[15:0];
      seg_len_4kb = 8'(n - 16'd1);
    end
  endfunction

  // seg_len 的组合逻辑见下方"EV 分段与整段可接收不变量"之后（依赖 ev_want32）

  // ---- EV 通道 1-beat 旁路缓冲
  //   目的：让"在飞读事务"一定能被接收 → 读机能及时回 R_IDLE 授 SC。
  //   否则会出现死锁环（实测）：引擎忙等 SC → 事件通道背压 → mux 卡在 R_DATA 等接收
  //   → 读机无法回 IDLE → SC 永远不被接受。
  //   约束：只有在"缓冲空 且 下游能收"时才发 AR，从而保证 AR 之后必有 1 beat 空间。
  //   FIFO 深度 = EV 允许提前读取的 beat 数（EV 段长 1 → 至多 1 个 AR 在飞，深度即容量）；
  //   AR 只在"缓冲未满"时发出 → 在飞事务必被接收（rready 恒 1），
  //   缓冲满 → 读机停发并回 R_IDLE → 可授 SC（防死锁性质保持）。
  //   相比深度 1：不再等下游 ev_rd_ready 才发 AR，事件阶段吞吐显著提升（P2 核心）。
  // ★WP2：EV 段长与缓冲深度（读往返次数 = 总拍数 / EV_SEG）
  //   现状 EV_SEG=8（256 B/段）⇒ 10 万拍要 1.25 万次读往返 ⇒ 58.2 ms（1.2 µs/拍）。
  //   ★ 段长直接加大到 32 会**死锁**：EV 续传要求 ifq_empty ⇒ 独占读通道 ⇒
  //     每事件一次的 SC（RMW）读被饿死 ⇒ 引擎等 SC、evt_reader 等数据（实测 beat_cnt 卡在 3040）。
  //     解法是"读方向多笔在飞"（EV 段与 SC 读可同时在飞）⇒ 需要显式的"待发 AR 来源"标志。
  //     故本轮先保持 EV_SEG=8，只做必要的 req/ack 握手（见 evt_reader.rd_ack）。
  //   约束：EV_FIFO_D 必须 ≥ EV_SEG（ev_room_ok 要求"剩余空间 ≥ 整段"）
  //   ★ 还要**额外预留一段在途**：ev_cnt 只统计"已收到未消费"的拍，**不含已发 AR 但未到的拍**
  //     ⇒ 若不预留，缓冲会被在途段 + 已收段一起写满 ⇒ 数据被覆盖。
  //     这里保守预留 EV_SEG ⇒ EV_FIFO_D = 3×EV_SEG。
  // ★§81：段长 8→32 的尝试**失败**（AXI base 也死锁，beat_cnt 卡 3040），已回退到 8/24。
  //   实测：EV_SEG=32 + EV_FIFO_D=96 ⇒ accepted 从 104303 掉到 3126，与原注释
  //   "加大到 32 会死锁（SC 被饿死，beat_cnt 卡在 3040）"**完全一致**。
  //   ⇒ 段长不能单独加大，必须先做 WP2 的"读方向多笔在飞"（放开 ifq_empty 门控），
  //     否则更长的段只会在"等 ifq_empty"上占用更久的独占窗口。
  localparam int EV_FIFO_D = 24;          // 深度：3×EV_SEG（缓冲 + 在途预留 + 余量）
  localparam int EV_SEG    = 8;           // EV 每段拍数（256 B = 16 条事件）
  logic              ev_buf_v [0:EV_FIFO_D-1];
  logic [DATA_W-1:0] ev_buf_d [0:EV_FIFO_D-1];
  logic              ev_buf_l [0:EV_FIFO_D-1];
  logic [3:0]        ev_wr, ev_rd;
  logic [4:0]        ev_cnt;

  // ---- EV 分段与"整段可接收"不变量 -------------------------------------------
  //   原实现 EV 段长固定 1 拍（防死锁：段间回 R_IDLE 可插 SC），代价是**每拍一次读往返**
  //   → 在真实 DDR 读延迟（PL DDR4 实测 7.2 拍@100MHz）下，事件段被延迟撑爆。
  //   现改为：段长 EV_SEG 拍，但**只在 FIFO 剩余槽位 ≥ 整段长度时**才发 AR，
  //   从而保持"在飞数据必可接收"（m_axi_rready 恒 1 于 R_DATA）→ 不会中途卡住 → 不死锁。
  wire [31:0] ev_want32    = (rd_rem_q  > 32'(EV_SEG)) ? 32'(EV_SEG) : rd_rem_q;    // 续传段
  wire [31:0] ev_new_want32 = (ev_rd_beats > 32'(EV_SEG)) ? 32'(EV_SEG) : 32'(ev_rd_beats); // 新请求首段
  wire        ev_room_ok    = (32'(EV_FIFO_D) - 32'(ev_cnt) - 32'(EV_SEG)) >= ev_want32;
  wire        ev_new_room_ok = (32'(EV_FIFO_D) - 32'(ev_cnt) - 32'(EV_SEG)) >= ev_new_want32;

  // ★WP3：APS 读使用**独立上下文**。
  //   原实现 APS 与 EV/SCAN 共用 rd_*（rd_addr_q/rd_rem_q/rd_kind_q）：只要 APS 在 EV 的
  //   整笔请求期间被受理，就会覆盖 EV 的续传上下文（历史死锁的直接原因，见 docs/多未完成队列设计.md §8.2）
  //   ⇒ 这也是"LDR 永远无法与事件阶段交织"的结构原因（交织必须同时保住两边的续传状态）。
  //   EV 与 SCAN 继续共用 rd_*：二者分处 T_EVT / T_SCANQUANT，永不重叠。
  logic [63:0] aps_addr_q;
  logic [31:0] aps_rem_q;
  logic        aps_ctx_active;                        // APS 请求进行中（含跨 4KB 分段）
  // ★APS **数据接收**在飞标志（与 aps_ctx_active 分离）：
  //   aps_ctx_active 在"发 AR"时就被清（534 行），而数据要晚几拍才回来
  //   ⇒ 用它做 aps_rd_valid 会漏掉数据（实测 T_LDR 卡在 row=1 rbeat=44）
  logic        aps_rd_active;
  logic [31:0] aps_rx_rem;
  logic        aps_last_seg;      // 本段是否为整行的最后一段（发 AR 时锁存，之后不再变）
  // 待发 AR 的来源：0 = rd_*（EV/SCAN），1 = SC，2 = APS
  logic [1:0]  ar_src_q;
  logic [1:0]  ar_src_iss_q;                          // 与 araddr/arlen 同拍锁存（握手拍只认快照）
  logic [7:0]  seg_len_iss_q;                         // 本笔 AR 的段长（同拍锁存）

  // 分段长度（EV 取 EV_SEG 拍；SCAN/APS 取整段；一律不跨 4KB）
  //   ★WP3：按"本笔待发 AR 的来源"选上下文（APS 用独立 aps_*）
  logic [7:0] seg_len;
  logic [7:0] seg_len_rd, seg_len_aps;
  always_comb begin
    logic [31:0] want;
    case (rd_kind_q)
      K_EV:    want = ev_want32;            // EV：段长 EV_SEG 拍（把读往返摊薄）；仍逐段回 R_IDLE 可插 SC
      default: want = rd_rem_q;             // SCAN：长 burst
    endcase
    seg_len_rd  = seg_len_4kb(rd_addr_q, want);
    seg_len_aps = seg_len_4kb(aps_addr_q, aps_rem_q);
    seg_len     = (ar_src_q == 2'd2) ? seg_len_aps : seg_len_rd;
  end

  logic              sc_rd_active;      // SC 读进行中（提前声明：ev_en 需排除 SC 读）
  logic [63:0]       ar_addr_q;         // 本笔 AR 的地址（错误溯源用，提前声明）
  //   ev_en 必须排除 SC 读！SC 读不写 rd_kind_q（为保留事件读的段间续传上下文），
  //   若只判 rd_kind_q==K_EV，SC 的 2 个 beat 会被推进 EV FIFO 当作事件记录 →
  //   evt_reader 提前收满 total_beats 而结束（实测 accepted 75577 < 104303，且扫描阶段饿死）。
  // ★WP5 第 B 步：SC 的**读**改走 native（local bus）。用一个"有效 R 通道"把两条来源统一，
  //   下游消费逻辑（IFQ 记账 / sc_rdata / 出队 / TMO）完全复用，不改语义。
  //   AXI 只再服务 EV / APS / OUT。
  logic             ui_sc_act;                 // native SC 读在飞
  //   ★不能依赖 ifq_empty/队首 kind：SC 单拍读的 IFQ 条目在**数据回来之前**就被弹出，
  //     若用 !ifq_empty 门控，末拍 native 数据会被路由到 AXI 路径而丢失
  //     （实测：第 2 笔 SC 的写永远等不到快照 sc_snap_v，sc_busy 卡死）。
  //     改成"谁在 valid 就是谁"：native 与 AXI 单读在飞、互斥，OR 不会互相屏蔽。
  wire              r_valid_e = USE_NATIVE_PL ? (ui_rd_valid | m_axi_rvalid) : m_axi_rvalid;
  wire              r_last_e  = ui_rd_valid ? ui_rd_last  : m_axi_rlast;
  wire [DATA_W-1:0] r_data_e  = ui_rd_valid ? ui_rd_data  : m_axi_rdata;
  // ★native 是单笔在飞、逐拍消费；借用 AXI 的 !ifq_empty 会在 IFQ 条目提前出队后卡死 native 读
  // ???184?2026-11-03 ??????**???????**?
  //   ? `ui_rd_ready = 1'b1` ????? native ??? FIFO ???????
  //   ???????? scan/SC ???IFQ ????? kind??? OUT/SC ????
  //   ????**????**?tb_ui_conc ? +JAM??????? IFQ????
  //   `ASKED=SEEN=300000 ? SCAN_BEATS=299999`??????? 32 ???
  //   ???????"?????"??? ??
  //     ? ui_sc_act?native SC ????????????"SC ???"????
  //     ? ? IFQ ???? SCAN
  // ★★§187（2026-11-03 仿真定位）：**SC 旁路必须限定在"SC 自己的窗口"内**。
  //   原式 `ui_sc_act | (!ifq_empty && hkind==K_SCAN)` 只要 SC 在飞就无条件放开弹出，
  //   而此刻 IFQ 队首可能是别的 kind（实测抓到 hkind=K_EV、hbeats=1、sc_act=1），
  //   那一拍被弹出却没有 scan/SC 认领 ⇒ 进虚空（tb_ui_conc 复现 SCAN_BEATS=299999，
  //   真机表现为整笔 32 拍消失、rq_out 永不回落、STATUS 恒 0x93）。
  //   收紧后：SC 在飞时，仅当 IFQ 已空（SC 条目已先退队）或队首确为 K_SC 才放开。
  assign ui_rd_ready = (ui_sc_act & (ifq_empty | (ifq_hkind == K_SC)))
                     | (!ifq_empty & (ifq_hkind == K_SCAN));

  wire ev_en         = !ifq_empty && (ifq_hkind == K_EV)     // ② 按在途活动 + 队首归属
                      && r_valid_e && !ui_rd_valid;
  wire ev_de         = (ev_cnt != 3'd0) && ev_rd_ready;
  wire ev_can_accept = (ev_cnt < 5'(EV_FIFO_D));
  wire rd_ready_ok   = (rd_kind_q == K_EV) ? ev_room_ok : 1'b1;

  // ★ 受理应答：把"电平握手"升级为"ack 握手"（ABS 收到即撤 rd_req）。
  //   必须与【受理分支完全同源】：SC(最高) → EV → SCAN 是 if/else 优先级链，
  //   若忽略优先级，SC 抢走受理权时会误发 ack ⇒ ABS 撤 req 而 mux 没受理 ⇒ 请求丢失。
  //   该表达式每次受理只成立 1 拍（受理后 rd_st 立即离开 R_IDLE）⇒ 天然是脉冲。

  // ---- SC（RMW）字节通道对齐（AXI4 A3.4.3）与跨机信号
  // ★★多笔在飞：addr/sel/lane/tag 改为队列存储；队首以 wire 别名暴露 ⇒ 下游 30 处引用零改动
  localparam int SQW = (SC_Q_D > 1) ? $clog2(SC_Q_D) : 1;

  logic [63:0] sc_addr_mem [0:SC_Q_D-1];
  logic [1:0]  sc_sel_mem  [0:SC_Q_D-1];
  logic [4:0]  sc_lane_mem [0:SC_Q_D-1];
  logic [SQW-1:0] sc_q_wp, sc_q_rp;
  logic [SQW:0]   sc_q_cnt;
  wire  sc_q_empty = (sc_q_cnt == '0);
  wire  sc_full    = (sc_q_cnt == SC_Q_D[SQW:0]);

  wire  [63:0] sc_addr_q = sc_addr_mem[sc_q_rp];     // ★队首别名（等价原单槽读）
  wire  [1:0]  sc_sel_q  = sc_sel_mem [sc_q_rp];
  wire  [4:0]  sc_lane_q = sc_lane_mem[sc_q_rp];
  wire  [1:0]  sc_tag_q  = sc_tag_mem [sc_q_rp];

  logic [63:0] sc_rd_addr_q;
  wire  [63:0] sc_addr_p4  = sc_addr_q + 64'd4;      // hi 事务地址
  wire  [4:0]  sc_lane_hi  = sc_addr_p4[4:0];        // hi 通道（随地址进位回绕）
  wire  [8:0]  sc_off_lo   = {sc_lane_q,  3'b000};   // lane × 8
  wire  [8:0]  sc_off_hi   = {sc_lane_hi, 3'b000};
  logic        sc_rd_beat;                            // SC 读：0=lo 1=hi
  // ★SC 正在等 hi 拍（跨界重发）：用它而不是共享的 ar_src_q 来判定这笔读走 local bus
  wire         sc_hi_req = USE_NATIVE_PL && sc_rd_active && sc_rd_beat;
  // （sc_rd_active 已在上方 EV FIFO 区提前声明，供 ev_en 使用）
  // ★★多笔在飞：`sc_busy` 由队列非空派生（等价原"RMW 进行中"语义，出队晚 1 拍）
  wire         sc_busy = (sc_q_cnt != '0);            // 跨机：有 SC 事务在排队/在飞

  // ★PRL：SC 受理条件**唯一来源**（受理分支与两个 ack 都引用它 ⇒ 天然同源）：
  //   · 不受 ifq_cnt<4 总门限（否则 APS/EV 占满 4 槽时 SC 拿不到授权 ⇒ 活锁）
  //   · 不要求 ifq_empty（AR 来源已由 ar_src_q 显式给出，可与在飞 burst 共存）
  // ★★多笔在飞（第 2 步）：队列不满即可受理（原 `!sc_busy` 要求队列**空** ⇒ 一次只 1 笔）。
  //   ⚠ 仍必须保留 `!sc_rd_active`：读机目前是**单上下文**（`sc_rd_addr_q`/`sc_rd_beat` 只有一份），
  //     若第二笔在"AR 已发、数据未回"时入队并发 AR，会覆盖第一笔的 hi 地址 ⇒ 数据错乱。
  //   ⇒ 本步只让**队列能容纳 4 笔**（top 可连续下发），读机仍逐笔处理；
  //     真正"多个 AR 同时在飞"需要把读机上下文改成数组（下一步）。
  wire sc_go = (rd_st == R_IDLE) && !sc_full && !sc_rd_active && !sc_req_seen && sc_req
               && (ifq_cnt != 4'd15);
  wire scan_acc_hit = (ifq_cnt < 4'd4) && (rd_st == R_IDLE)
                     && !sc_go                                                // SC 优先
                     && !(ev_rd_req && ev_new_room_ok && ifq_empty)          // EV 次之
                     && scan_rd_req && !scan_req_seen && !rd_active;         // ★ 与受理分支同源
  assign scan_rd_ack = scan_acc_hit;
  // ★WP2：EV 受理应答（与 EV 受理分支**同源**：SC 优先 → EV → …）
  //   evt_reader 的请求改为电平保持到本 ack ⇒ 脉冲在主口忙时不会被丢（否则双方互等死锁）。
  wire ev_acc_hit = (ifq_cnt < 4'd4) && (rd_st == R_IDLE)
                   && !sc_go && !scan_acc_hit                               // SC → SCAN 优先
                   && ev_rd_req && ev_new_room_ok && ifq_empty;
  assign ev_rd_ack = ev_acc_hit;
  logic        sc_wr_pending;                         // 读机 → 写机：写回待发

  // ---- SC 2-beat 合并（吞吐优化）
  //   一次 RMW 要更新 lo/hi 两个相邻 4B word（HWC 下 bin_L / bin_L+1 相差 4B），
  //   合并为"一次 2-beat burst"可省掉一整套 AR→R / AW→B 往返。
  //   约束（AXI4 A3.4.1）：burst 不得跨 4KB 边界。地址 4B 对齐时唯一会跨界的取值是 A[11:0]==0xFFC
  //   → 仅此情况退回"两次单 beat"（原路径）。
  //   sc_addr_q 在整个 RMW 期间稳定（sc_busy 自 sc_gnt 保持到 sc_done），故可直接组合判定。
  // ★ 2026-10-21：板上 ERR_AXI（BRESP 非 OKAY 173 次）首错落在 SC 的 4 字节窄写上。
  //   先把 SC 切成"一律单笔"（lo / hi 各一笔 4B 事务），绕开 2-beat 合并窄写。
  //   A/B：SC_SINGLE_BEAT 改 0 即恢复原 2-beat 合并路径。
  localparam bit SC_SINGLE_BEAT = 1'b1;
  wire         sc_2beat_ok = !SC_SINGLE_BEAT && (sc_addr_q[11:0] != 12'hFFC);

  //   写数据字节通道对齐（A3.4.3）：beat0 在 lane_lo、beat1 在 lane_hi（随地址进位回绕）
  //   （A2-2b：该组装块已下移到"写上下文 FIFO 声明"之后 —— 见 sc_wd_lo/sc_wd_hi）

  // rready：在飞事务必被接收（空间已在发 AR 前由 ev_can_accept 保证）
  // ★AXI4 主口义务：已发出的 AR，其返回数据**必须无条件接收**。
  //   原来用 !ifq_empty 近似"有在途就收"，前提是 IFQ 记账与 rvalid 同步；
  //   实测 IFQ 条目会在数据回来之前出队（ifq_cnt=0 而 rvalid=1）⇒ rready=0 ⇒
  //   从设备读 FIFO 灌满 ⇒ arready 拉低 ⇒ AR 永久挂死（native 整机 accepted=4 停在此）。
  //   空间保护在"发 AR 前"由 ev_can_accept / seg 长度不变式保证，不在收侧。
  assign m_axi_rready = 1'b1;

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      rd_st       <= R_IDLE;
      m_axi_arvalid <= 1'b0;
      ui_rd_req   <= 1'b0;          // ★第 B 步：native SC 读请求/在飞标志
      ui_sc_act   <= 1'b0;
            ar_addr_q <= m_axi_araddr;   // 记下这笔 AR 的地址（错误时溯源用）
      rd_addr_q   <= 64'h0;
      rd_rem_q    <= 32'h0;
      rd_kind_q   <= K_EV;
      rd_active   <= 1'b0;
      sc_req_seen <= 1'b0;
      scan_req_seen <= 1'b0;
      // ★★多笔在飞：队列存储与指针必须复位（不变式 6）
      for (int qi = 0; qi < SC_Q_D; qi++) begin
        sc_addr_mem[qi] <= 64'h0;
        sc_sel_mem[qi]  <= 2'd0;
        sc_lane_mem[qi] <= 5'd0;
        sc_tag_mem[qi]  <= 2'd0;
      end
      sc_q_wp      <= '0;
      sc_q_rp      <= '0;
      sc_q_cnt     <= '0;
      sc_rd_addr_q <= 64'h0;
      sc_rd_beat  <= 1'b0;
      sc_rd_active<= 1'b0;
      // ★WP3：新增上下文/来源寄存器必须复位（否则 X 污染，历史上 TB 由 5/5 变 0/5 就是这个原因）
      aps_addr_q    <= 64'h0;
      aps_rem_q     <= 32'h0;
      aps_ctx_active<= 1'b0;
      ar_src_q      <= 2'd0;
      ar_src_iss_q  <= 2'd0;
      seg_len_iss_q <= 8'd0;
      sc_rdata_lo <= 32'h0;
      sc_rdata_hi <= 32'h0;
      sc_rd_val   <= 1'b0;
      sc_gnt      <= 1'b0;
      ifq_wp      <= 4'd0;
      ifq_rp      <= 4'd0;
      ifq_cnt     <= 4'd0;
      ifq_age     <= 15'd0;
      ifq_tmo_cnt <= 7'd0;
    end else begin
      sc_rd_val <= 1'b0;
      sc_gnt    <= 1'b0;
      if (!sc_req) sc_req_seen <= 1'b0;
      if (!scan_rd_req) scan_req_seen <= 1'b0;   // 请求撤销 ⇒ 允许下一次受理

      // ★★多笔在飞：队列出队 + 计数（入队/出队可能同拍 ⇒ 合并成一次赋值，避免多驱动）
      if (sc_done) begin
        sc_q_rp <= sc_q_rp + 1'b1;
        if (!sc_go) sc_q_cnt <= sc_q_cnt - 1'b1;      // 同拍又入队 ⇒ 净变化 0
      end else if (sc_go) begin
        sc_q_cnt <= sc_q_cnt + 1'b1;
      end

      // ★PRL：SC 通道**移出 `ifq_cnt<4` 总门限**，且**不再要求 `ifq_empty`**（见 sc_go 声明处）。
      if (sc_go) begin
        // ★★多笔在飞：写入**队尾**（队首由 sc_q_rp 索引）。
        //   第 1 步 sc_go 仍要求 !sc_busy（即队列空）⇒ 实际只会用到 1 个槽，行为逐拍等价原单槽。
        sc_rd_addr_q <= sc_addr;
        sc_addr_mem[sc_q_wp] <= sc_addr;
        sc_lane_mem[sc_q_wp] <= sc_addr[4:0];
        sc_sel_mem [sc_q_wp] <= sc_word_sel[(int'(sc_req_tag) * 2) +: 2];  // A2：按请求来源取
        sc_tag_mem [sc_q_wp] <= sc_req_tag;                               // A1：锁存来源 tag
        sc_q_wp      <= sc_q_wp + 1'b1;
        sc_rd_beat   <= 1'b0;
        sc_gnt       <= 1'b1;
        sc_req_seen  <= 1'b1;
        sc_rd_active <= 1'b1;                          // 独立上下文，不动 rd_*（事件读可续传）
        ar_src_q     <= 2'd1;                          // ★ 本笔 AR 取 SC 上下文
        rd_st        <= R_AR;
      end else if (ifq_cnt < 4'd4)
      case (rd_st)
        // ------------------------------------------------ 读仲裁
        R_IDLE: begin
          if (ev_rd_req && ev_new_room_ok && ifq_empty) begin
            rd_addr_q <= ev_rd_addr;
            rd_rem_q  <= ev_rd_beats;
            rd_kind_q <= K_EV;
            rd_active <= 1'b1;
            ar_src_q  <= 2'd0;
            rd_st     <= R_AR;
          end else if (scan_rd_req && !scan_req_seen && !rd_active) begin
            /* ★ 上板/慢 B 实测（2026-10-20）：`rd_*` 上下文（rd_addr_q/rd_rem_q/rd_active）
             *   被 SCAN 与 APS/LDR 共用。原实现 SCAN 分支**无条件**抢占 ⇒ 当 APS/LDR 的
             *   请求被 4KB 边界切成多段（LDR 行读 stride=3840B=120 拍 ⇒ 必被切）时，
             *   中间被 SCAN 覆盖上下文 ⇒ 续传丢失 ⇒ 永远等不到 rd_last ⇒ 死锁。
             *   慢 B（真板 149~2047 拍）会让 scan 读滞后进 LDR 阶段 ⇒ 必然重叠。
             *   修法：SCAN 只允许在"无待续传"或"待续传的本来就是 SCAN"时复用上下文
             *   （SCAN→SCAN 行为不变，保证主回归时序不变）。
             *   ★WP3：APS 已独立上下文 ⇒ 与 SCAN 不再争用 rd_*。 */
            rd_addr_q     <= scan_rd_addr;
            rd_rem_q      <= scan_rd_beats;
            rd_kind_q     <= K_SCAN;
            rd_active <= 1'b1;
            scan_req_seen <= 1'b1;          // ★ 电平去重：防止同一笔被二次受理
            ar_src_q  <= 2'd0;
            rd_st     <= R_AR;
          // ★PRL：APS 用**单调安全的插空隙规则**（无新增状态、不可能死锁）：
          //   只有当 EV/SCAN **此刻用不了**读通道时才让 APS 进：
          //     · !rd_pending  —— 对手没有待续传（EV 已结束或还没开始）
          //     · ev_cnt != 0  —— 对手被自己的缓冲空间挡住（续传要求 ev_cnt==0），
          //                       此刻它无论如何发不出 AR ⇒ 让给 APS 是零机会成本
          //   反之（rd_pending && ev_cnt==0）APS 让行 ⇒ EV 的可用能力丝毫不减，
          //   最坏退化为"串行"（无加速），绝不饿死/挂死。
          // ★§73：把 `ev_cnt != 0` 改为 `!rd_ready_ok`，与 EV 续传（`:485`）、真正
          //   因为 `rd_ready_ok` 为假才发不出 AR）严格一致。
          //   旧条件 `ev_cnt != 0` 与注释"对手被自己的缓冲空间挡住（续传要求 ev_cnt==0）"不符：
          //   EV 续传的真实门控是 `rd_ready_ok`（缓冲未满即可续传），所以只要 EV 缓冲里有一点
          //   数据（ev_cnt!=0）APS 就能抢占 ⇒ EV 被 LDR 的 2 段/行（第二窗 1200 次）反复打断，
          //   实测 accepted 从 104287 掉到 23880（约 23%）。
          //   改为 `!rd_ready_ok` 后，只有 EV **真的发不出 AR** 时才让 APS 插空隙（零机会成本），
          //   与计划 §WP3"APS 低优先级插空隙 + 防饿死"一致；EV 终会结束，APS 不会饿死。
          end else if (aps_rd_req && !aps_ctx_active && ifq_empty &&
                       (!(rd_active && (rd_rem_q != 32'd0)) || !rd_ready_ok)) begin
            // ★WP3：APS 用**独立上下文**（不再覆盖 rd_*）⇒ 可与 EV 段交织而不丢续传状态
            aps_addr_q     <= aps_rd_addr;
            aps_rem_q      <= 32'((32'(aps_rd_bytes) + 32'(BEAT_BYTES) - 32'd1) / 32'(BEAT_BYTES));
            aps_ctx_active <= 1'b1;
            ar_src_q       <= 2'd2;
            rd_st          <= R_AR;
          // ★ 必须检查 rd_rem_q：真机上 rd_active 可能因 rlast 判定错过而残留，
          //   此时 rd_rem_q 已为 0，若无条件续传就会多发一个 AR（实测 +32 拍/次，累计 +64）。
          // ★★WP2 第 1 步（2026-10-31）：EV/SCAN **续传**去掉 `ifq_empty` 门控
          //
          //   原条件 `rd_active && rd_ready_ok && ifq_empty && (rd_rem_q != 0)` 要求
          //   IFQ **完全空**才能发下一段 ⇒ 严格「单笔在飞」：发 128 拍 → 等这 128 拍
          //   全部返回**并出队** → 才发下一段。
          //
          //   代价（实测，整板 TB + 真 MIG native UI，scratch 在 PL DDR4）：
          //     9.6 MB 扫描 = 300,000 拍 = 2,344 段，每段一次完整跨域往返
          //     （100 MHz ↔ 300 MHz 桥 + MIG 读延迟）
          //     ⇒ 吞吐 1.6 拍/us，扫一遍要 188 ms（而 AXI 路径只要 3 ms）
          //     ⇒ abs.state 卡在 S_SCAN ⇒ scan_done 不置位 ⇒ T_SCANQUANT 出不去
          //     ⇒ event_int8 一笔不写、STATUS 的 SCAN_DONE/QUANT_DONE 从不出现
          //
          //   为什么放开是安全的（三点都已静态核实）：
          //     1) IFQ 深度 IFQ_D=16，外层总门限 `ifq_cnt < 4'd4`（L489）天然限流
          //        ⇒ 最多 4 条在飞，不会溢出
          //     2) R 引擎已按**队首**匹配并逐拍递减 `ifq_beats`，收满即出队
          //        （L666 递减、L685 `r_last_e || ifq_hbeats==1` 出队，WP0 的成果）
          //     3) native UI 的 AR 按序发、R 按序回 ⇒ 队首匹配天然正确
          //        （不同通道混排才需要按 kind 路由，这里 UI 是单通道顺序）
          //
          //   保留 `rd_ready_ok`：那是下游（absmax_quant 的 rb_*/wq_*）的缓冲空间，
          //   与 IFQ 无关，必须继续遵守，否则丢数据。
          //
          //   不动另外三处（EV 新请求 L493 / APS 新请求 L531 / APS 续传 L545），
          //   它们涉及跨来源交织，留待 WP3 一起做 —— 本轮只解扫描吞吐。
          end else if (rd_active && rd_ready_ok && (rd_rem_q != 32'd0)) begin
            ar_src_q  <= 2'd0;
            rd_st     <= R_AR;                             // 继续未完成读的下一段
          // ★WP3：APS 的跨 4KB 续传（独立上下文；不要求 rd_active）
          end else if (aps_ctx_active && ifq_empty && (aps_rem_q != 32'd0)) begin
            ar_src_q  <= 2'd2;
            rd_st     <= R_AR;
          end
        end

        // ------------------------------------------------ 发 AR
        R_AR: begin
          // ★WP3：载荷（地址/长度/尺寸/来源/段长）只在 arvalid 还是 0 时锁存一次 ——
          //   AXI4 要求 VALID 拉高后载荷保持稳定，直到 READY 采样（中途改写会发出错地址）。
          if (!m_axi_arvalid && !ui_rd_req) begin
            m_axi_araddr  <= (ar_src_q == 2'd1) ? sc_rd_addr_q
                           : (ar_src_q == 2'd2) ? aps_addr_q : rd_addr_q;
            // SC：合并时 1 次 2-beat burst（lo+hi）；跨界时 1 beat（随后再补 hi 的单 beat 事务）
            m_axi_arlen   <= (ar_src_q == 2'd1) ? (sc_2beat_ok ? 8'd1 : 8'd0) : seg_len;
            m_axi_arsize  <= (ar_src_q == 2'd1) ? 3'd2 : 3'($clog2(BEAT_BYTES));
            ar_src_iss_q  <= ar_src_q;
            seg_len_iss_q <= seg_len;
            // ★第 B 步：SC / SCAN 的读走 local bus（不发 AR）；EV/APS 仍走 AXI
            // ★新增 sc_hi_req 条件（台账 §43）：SC 跨界时 hi 拍要单独再发一笔读，
            //   而 ar_src_q 是共享寄存器、期间可能被 APS/EV 改成别的值 ⇒ 只看 ar_src_q
            //   会把这笔读按 APS/EV 发起、或干脆不发（实测 sc_rd_beat 永远停在 1）。
            if (USE_NATIVE_PL &&
                ((ar_src_q == 2'd1) || sc_hi_req ||
                 ((ar_src_q == 2'd0) && (rd_kind_q == K_SCAN)))) begin
              ui_rd_addr  <= (ar_src_q == 2'd1) ? sc_rd_addr_q
                           :  sc_hi_req         ? sc_addr_p4
                           :                      rd_addr_q;
              //  ★§159 第 1 步（关键语义改动）：EV/SCAN 的 beats 从"本段长度"改为"整笔余量"
              //
              //    改前：8'(seg_len)              ⇒ 每次只告诉 mig_ui_master "发这一段"（≤128 拍）
              //          ⇒ 每段都要「请求 → 发 129 条 → 等全部返回 → 结束 → 新请求」
              //          ⇒ 300,000 拍 = 2,325 段，实测 [gate] r_todo=0 占 45%（45% 的时间在等）
              //
              //    改后：20'(rd_rem_q - 1)        ⇒ 一次告诉它"还剩这么多"，它内部连续发完
              //          mig_ui_master 的 r_todo 是 count 语义（rd_beats+1），所以传 余量-1
              //
              //    注意：rd_rem_q 是 32 位，截到 20 位安全（≤ 300,000 < 2^20 = 1,048,576）。
              //    SC/SC-hi 两路保持原样（单/双拍，8 位足够）。
              ui_rd_beats <= (ar_src_q == 2'd1) ? 20'(sc_2beat_ok ? 8'd1 : 8'd0)
                           :  sc_hi_req         ? 20'd0
                           :                      20'(rd_rem_q - 32'd1);
              ui_rd_req   <= 1'b1;
            end else begin
              m_axi_arvalid <= 1'b1;
            end
          end
          if ((m_axi_arvalid && m_axi_arready) || (ui_rd_req && ui_rd_ack)) begin
            m_axi_arvalid <= 1'b0;
            ui_rd_req     <= 1'b0;
            // native SC 读在飞：其数据从 ui_rd_* 取（见"有效 R 通道"）
            ui_sc_act     <= USE_NATIVE_PL &&
                             ((ar_src_iss_q == 2'd1) || ((ar_src_iss_q == 2'd0) && (rd_kind_q == K_SCAN)));
            // ① 入队：本 burst 归属与拍数（供 R 侧按队首路由）—— 一律用**快照**
            ifq_kind [ifq_wp] <= (ar_src_iss_q == 2'd1) ? K_SC
                               : (ar_src_iss_q == 2'd2) ? K_APS : rd_kind_q;
            ifq_tag  [ifq_wp] <= (ar_src_iss_q == 2'd1) ? sc_tag_q : 2'd0;
            //  ★§159 第 2 步（关键）：记账粒度从"一段"改为"整笔"
            //
            //    第 1 步实测证明：native 模式下一次请求已覆盖整笔（ui_rd_beats = rd_rem_q-1），
            //    但这里仍按 seg_len_iss_q+1（≤129）记账 ⇒ 收满 129 拍就出队
            //    ⇒ 剩余 299,871 拍无条目 ⇒ scan_rd_valid 停发 ⇒ rd_cnt 只到 1,280（丢 99.7%）。
            //
            //    改法（仅 EV/SCAN 走 native 时；SC/APS 路径完全不变）：
            //      · ifq_beats  = rd_rem_q（整笔剩余，非阻塞赋值取本笔开始前的值）
            //      · ifq_lastreq= 1（整笔就是最后一笔，R 引擎据此认 rd_last）
            //      · rd_rem_q   = 0、rd_active = 0（不再逐段续传，否则会重复发同一整笔）
            //      · rd_addr_q  不推进（mig_ui_master 内部按 32 B 递增 app_addr）
            ifq_beats[ifq_wp] <= (ar_src_iss_q == 2'd1) ? (sc_2beat_ok ? 19'd2 : 19'd1)
                                 : ((USE_NATIVE_PL && (ar_src_iss_q == 2'd0))
                                      ? 19'(rd_rem_q)                          // ★整笔
                                      : (19'(seg_len_iss_q) + 19'd1));         // AXI 路径仍按段
            ifq_coflo[ifq_wp] <= sc_off_lo;            // ③-1：本笔的字节通道上下文
            ifq_cofhi[ifq_wp] <= sc_off_hi;
            // ★WP3：last 判定必须按**来源**看各自上下文的余量（APS 独立上下文 ⇒ 不能只看 rd_rem_q；
            //   否则 APS 的最后一拍永远不置 last ⇒ ldr_path 等不到行结束 ⇒ T_LDR 挂死）
            // ★§159：native 的 EV/SCAN 一次覆盖整笔 ⇒ 本笔即最后一笔
            ifq_lastreq[ifq_wp] <= ((ar_src_iss_q == 2'd0) &&
                                    ((USE_NATIVE_PL) || (rd_rem_q <= (32'(seg_len_iss_q) + 32'd1)))) ||
                                   ((ar_src_iss_q == 2'd2) && (aps_rem_q <= (32'(seg_len_iss_q) + 32'd1)));
            ifq_wp            <= ifq_wp + 4'd1;
            ifq_cnt           <= ifq_cnt + 4'd1;
            // 多未完成：地址/余量指针改在**发 AR 侧**推进；★WP3：按**来源**推进各自上下文
            if (ar_src_iss_q == 2'd2) begin
              aps_addr_q <= aps_addr_q + 64'((32'(seg_len_iss_q) + 32'd1) * 32'd32);
              aps_rem_q  <= aps_rem_q  - (32'(seg_len_iss_q) + 32'd1);
              if (aps_rem_q <= (32'(seg_len_iss_q) + 32'd1)) aps_ctx_active <= 1'b0;
            end else if (ar_src_iss_q == 2'd0) begin
              if (USE_NATIVE_PL) begin
                //  ★§159：整笔已交给 mig_ui_master ⇒ 余量清零、不再续传
                //    （第 1 步实测：不清零会重复发，en 达 406,518 > 300,000）
                rd_rem_q  <= 32'd0;
                rd_active <= 1'b0;
              end else begin
                rd_addr_q <= rd_addr_q + 64'((32'(seg_len_iss_q) + 32'd1) * 32'd32);
                rd_rem_q  <= rd_rem_q  - (32'(seg_len_iss_q) + 32'd1);
                // ★ 本段就是最后一段 ⇒ 立即清续传标志，不再依赖 rlast 的时序巧合
                if (rd_rem_q <= (32'(seg_len_iss_q) + 32'd1)) rd_active <= 1'b0;
              end
            end
            rd_st             <= R_IDLE;               // ② 解耦：发完 AR 即回仲裁（不等数据）
          end
        end

        default: rd_st <= R_IDLE;
      endcase

      // ================================================================
      //  ② R 引擎（独立于 AR 侧）：由在途 FIFO 队首驱动，按类目路由数据
      // ================================================================
      // ★ 兜底：剩余拍数为 0 时不允许 rd_active 残留（残留会触发多余续传/重装载）
      if (rd_active && (rd_rem_q == 32'd0)) rd_active <= 1'b0;
      // ★SC 读数据捕获：走自己的上下文与计数，**不依赖 IFQ**（台账 §38）
      //   原因：SC 的 IFQ 条目可能在数据回来前就被 IFQ_TMO 强制出队（实测 ifq_cnt=0 而 sc_busy=1）
      //   ⇒ 原来按 ifq_hkind==K_SC 捕获会永远等不到 ⇒ sc_rd_val/sc_wr_pending 都不产生 ⇒ sc_busy 永 1。
      if (USE_NATIVE_PL && sc_rd_active && ui_rd_valid) begin
        if (!sc_rd_beat) begin
          sc_rdata_lo  <= ui_rd_data[sc_off_lo +: 32];     // 用 SC 自己的 lane 偏移
          sc_rd_beat   <= 1'b1;
          if (!sc_2beat_ok) begin
            sc_rd_addr_q <= sc_addr_p4;                    // 跨界：hi 走独立单 beat 事务
            rd_st        <= R_AR;
          end
        end else begin
          sc_rdata_hi   <= ui_rd_data[sc_off_hi +: 32];
          sc_rd_val     <= 1'b1;
          sc_rd_val_tag <= sc_tag_q;                       // 来源取自 SC 自己的 tag
          sc_rd_beat    <= 1'b0;
          sc_rd_active  <= 1'b0;
          ui_sc_act     <= 1'b0;                           // native SC 读在飞标志随之清
        end
      end

      if (!ifq_empty && r_valid_e) begin        // ★两条来源统一：native SC 或 AXI
        if (!USE_NATIVE_PL && (ifq_hkind == K_SC)) begin   // AXI 模式仍走 IFQ 路由；native 模式由上方独立路径捕获
          // ★ WP0：SC 分支同样递减剩余拍数（原来只在非 SC 分支递减 ⇒ 拍数记账口径不统一）
          ifq_beats[ifq_rp] <= ifq_hbeats - 19'd1;
          if (!sc_rd_beat) begin
            sc_rdata_lo  <= r_data_e[ifq_hoflo +: 32];        // beat0 = lo（③-1：用队首上下文）
            sc_rd_beat   <= 1'b1;
            if (!sc_2beat_ok) begin
              sc_rd_addr_q <= sc_addr_p4;                     // 跨界：hi 走独立单 beat 事务
              rd_st        <= R_AR;
            end
            // 2-beat：留在 R 引擎直接收 beat1（hi）
          end else begin
            sc_rdata_hi   <= r_data_e[ifq_hofhi +: 32];        // ③-1：用队首上下文
            sc_rd_val     <= 1'b1;                            // 引擎据此更新 wdata
            sc_rd_val_tag <= ifq_htag;                        // 随数据回送来源（取自队首）
            sc_rd_beat    <= 1'b0;
            sc_rd_active  <= 1'b0;
          end
        end else begin
          // 非 SC：按**队首条目**计数（rd_* 已改为发 AR 侧指针，收侧不再动它）
          ifq_beats[ifq_rp] <= ifq_hbeats - 19'd1;
          // ★PRL（关键修复）：这里的 rd_active 属于 **rd_\* 上下文（EV/SCAN）**，
          //   必须限定 `ifq_hkind != K_APS`。否则 APS 的 burst 作为 IFQ 唯一条目结束时
          //   （rlast && cnt==1）会把 EV 的续传标志清掉 ⇒ EV 还剩几万拍却再也发不出 AR
          //   （实测：rd_rem_q=99984 而 rd_active=0 ⇒ 事件流卡在 beat_cnt=16）。
          // ★§77.4：清 rd_active 必须用**同通道**的 rlast。
          //   r_last_e 是 `ui_rd_valid ? ui_rd_last : m_axi_rlast`（跨通道合成），而
          //   IFQ 按"发 AR 顺序"排队、两条通道数据返回顺序不同（EV 走 AXI 多段在飞，
          //   SC/SCAN 走 ui 单笔按序）⇒ ui 的 rlast 会配上 EV 的队首 ⇒ **误清 rd_active**
          //   ⇒ EV 还剩数万拍却再也不发 AR ⇒ evt_reader 卡在 S_STREAM 等不满
          //   （实测 beat_cnt=33478、rd_rem_q=0、rd_active=0、ifq_cnt=0、mux_st=0）。
          if (((ifq_hkind == K_EV)   && m_axi_rvalid && m_axi_rlast) ||
              ((ifq_hkind == K_SCAN) && (USE_NATIVE_PL ? (ui_rd_valid && ui_rd_last)
                                                       : (m_axi_rvalid && m_axi_rlast))))
            if (ifq_hlast && (ifq_cnt == 4'd1)) rd_active <= 1'b0;             // 整批完成
        end
        // 出队：本**条目**的最后一拍（所有类目）
        //   ★ 兜底：不能只靠 rlast（真机/多段场景下可能漏看）⇒ 队首条目只剩
        //     1 拍时同样出队，避免条目永久滞留 ifq（会导致：续传不发 + sc_gnt 永不给）。
        if (r_last_e || (ifq_hbeats == 19'd1)) begin
          ifq_rp  <= ifq_rp + 4'd1;
          ifq_cnt <= ifq_cnt - 4'd1;
          // ★第 B 步：native 读（SC / SCAN）条目收完 ⇒ native 读上下文结束
          if ((ifq_hkind == K_SC) || (ifq_hkind == K_SCAN)) ui_sc_act <= 1'b0;
        end
      end

      // ---- IFQ 出队兜底（WP0）：队首 IFQ_TMO 拍内无任何 R 数据流入 ⇒ 强制出队 ----------
      //   触发场景：从设备对某笔 AR 既不返数据也不回 rlast（真机 MIG/DDR4 窄传输可能发生）
      //   ⇒ 条目永久滞留 ⇒ ifq_empty 恒 0 ⇒ 读通道彻底堵死。
      //   处理：强制丢弃队首并计数（死锁降级为"可观测的丢事务"），ifq_tmo_cnt 经 dbg4_state 暴露。
      if (!ifq_empty) begin
        if (r_valid_e) begin
          ifq_age <= 15'd0;                     // 有数据流入 ⇒ 重新计时
        end else if (ifq_age >= IFQ_TMO[14:0]) begin
          ifq_rp      <= ifq_rp + 4'd1;
          ifq_cnt     <= ifq_cnt - 4'd1;
          ifq_tmo_cnt <= (ifq_tmo_cnt != 7'h7F) ? (ifq_tmo_cnt + 7'd1) : 7'h7F;
          ifq_age     <= 15'd0;
        end else begin
          ifq_age <= ifq_age + 15'd1;
        end
      end else begin
        ifq_age <= 15'd0;
      end
    end
  end

  // ---- 读数据转发（EV 经旁路缓冲；SCAN/APS 直连）
  assign ev_rd_data    = ev_buf_d[ev_rd];
  assign ev_rd_valid   = (ev_cnt != 3'd0);
  assign ev_rd_last    = (ev_cnt != 3'd0) && ev_buf_l[ev_rd];   // 必须与 valid 同拍，否则 evt_reader 误判批次结束

  assign scan_rd_data  = r_data_e;
  assign scan_rd_valid = !ifq_empty && (ifq_hkind == K_SCAN) && r_valid_e;   // ②
  assign scan_rd_last  = scan_rd_valid && ifq_hlast && (ifq_hbeats == 19'd1);

  assign aps_rd_data   = r_data_e;
  // ★APS 数据接收：与 SC 同构，用"请求拍数"计数，不依赖 IFQ（台账 §39）
  //   APS 恒走 AXI，故计数只看 m_axi_rvalid；条目提前出队也不会再丢数据。
  // ★§71.4：置位条件必须与"aps_rem_q 扣减"（`:525/:546`）**完全一致**，否则两套记账脱节：
  //   旧条件 `aps_ar_fire`（含 rd_st==R_AR && ar_src_q==2）比扣减条件**窄** ——
  //   段 2 的 AR 若在 rd_st!=R_AR 或走 ui 通道时握手，则 rem 扣了（8→0）、last_seg 不更新（恒 0）
  //   ⇒ aps_rd_last 永不产生 ⇒ ldr_path 的 S_RD 只靠 rd_last 退行 ⇒ 卡死（波形实测
  //   t=10845000 APSREM=0/CTX=0 而 LASTSEG 仍 0）。
  //   现在统一用"AR 握手 且 快照来源为 APS"，段长取同拍快照 seg_len_iss_q（不用组合 seg_len，
  //   后者依赖可能已被改写的 ar_src_q）。
  wire aps_ar_enq = ((m_axi_arvalid && m_axi_arready) || (ui_rd_req && ui_rd_ack)) &&
                    (ar_src_iss_q == 2'd2);

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      aps_rd_active <= 1'b0;
      aps_rx_rem    <= 32'd0;
      aps_last_seg  <= 1'b0;
    end else if (aps_ar_enq) begin
      aps_rd_active <= 1'b1;
      aps_rx_rem    <= 32'(seg_len_iss_q) + 32'd1;      // 本段真实拍数（同拍快照）
      // 与 `:542` 的 lastreq 判定、`:549` 的 rem 扣减用**同一表达式**（此刻 aps_rem_q 尚未扣减）
      aps_last_seg  <= (aps_rem_q <= (32'(seg_len_iss_q) + 32'd1));
    end else if (aps_rd_active && m_axi_rvalid) begin
      if (aps_rx_rem <= 32'd1) aps_rd_active <= 1'b0;   // 本段最后一拍
      else                     aps_rx_rem    <= aps_rx_rem - 32'd1;
    end
  end

  assign aps_rd_valid  = aps_rd_active && m_axi_rvalid;   // ②
  // ★同样不能用 IFQ（条目提前出队 ⇒ last 永不来 ⇒ LDR 卡在行尾，实测 rbeat=120 却不退行）
  //   条件 = 本段最后一拍 且 没有后续段（aps_rem_q 已在发 AR 时扣除，为 0 表示整行结束）
  // ★§70：aps_last_seg 是"发 AR 时锁存"的值，一旦那次锁存取了错值（例如被非 APS 的 AR
  //   覆盖），rd_last 就永不产生 —— 而 ldr_path 的 S_RD **只靠 rd_last 退行**（ldr_path.sv:278），
  //   于是整机卡死在第二窗某一行（实测 rbeat=112、rx_rem=1、last_seg=0 → 死锁）。
  //   这里加动态兜底：段末且"整块已无剩余"（aps_rem_q==0，发 AR 时已扣减）也认作整行结束。
  //   语义安全：rem==0 表示本行所有段都已发出，本段最后一拍即整行最后一拍。
  assign aps_rd_last   = aps_rd_valid && (aps_rx_rem <= 32'd1) &&
                         (aps_last_seg || (aps_rem_q == 32'd0));

  // ==========================================================================
  //  写机（wr_st）—— 与读机并行
  // ==========================================================================
  // 多未完成：发放（AW/W）不再等 B，W_RESP 状态已移除
  typedef enum logic [1:0] { W_IDLE, W_AW, W_W } wr_st_e;
  wr_st_e wr_st;

  logic        wr_is_sc;
  // ★WP5：native 写完成脉冲（posted 语义）。声明放在写机之前——完成产生块在本文件更早处引用它。
  logic        ui_clr_done;   // CLEAR 完成
  logic        ui_sc_done;    // SC 写回完成
  logic        ui_issue;      // native 选中 SC（清 sc_wr_pending 用）
  logic        sc_snap_v;     // SC 写数据/字节使能快照已就绪（sc_rd_val_q 后置 1）
  // 置位逻辑放在文件末尾（那里 sc_rd_val_q 已声明）
  // ★ 上板实测（2026-10-20）：sc_2beat_ok 是组合判定（依赖引擎活地址 sc_addr_q），
  //   AW 与随后的 W 拍之间 sc_addr_q 可能被推进 ⇒ 两处判定不一致 ⇒
  //   AW 声明 2 拍却只发 1 拍（或反之）⇒ 从设备等第 2 拍、wready 不拉高 ⇒ 卡死 W_W。
  //   证据：板上 tstate=T_SCANQUANT、wr_st=W_W、wr_empty=0、ACC 已=48562。
  //   修法：受理该笔 SC 写时锁存判定到 sc_2b_q，AW/W/wr_final 全用锁存值。
  logic        sc_2b_q;
  logic [63:0] wr_addr_q;
  logic [2:0]  wr_size_q;
  logic        sc_wr_beat;
  // ★ WP1：OUT 写的多拍 burst 支持（仅清零用；单拍路径行为完全不变）
  logic [7:0]  wr_burst_q;        // AWLEN = 总拍数-1（清零时 127 ⇒ 4 KB burst）
  logic [7:0]  wr_bcnt_q;         // 剩余待发拍数（不含当前拍）
  logic        wr_zero_q;         // 全零写模式
  wire         wr_multi = !wr_is_sc && wr_zero_q && (wr_burst_q != 8'd0);
  // ★ 末拍（wlast=1）是否**已经完成握手** —— 用来区分"末拍已发（可以不等 wready 直接收尾）"
  //   与"末拍还没发（必须保持 wvalid 继续等）"。上板/压力档实测：用 sc_wr_beat 判断会把
  //   2-beat 写的第 2 拍直接丢掉（AW=1255 但 W=2507、从机等 WLAST 死锁）。
  logic        wlast_done_q;
  logic        out_req_seen;

  // 写数据组装（组合）：SC 用引擎更新后的 sc_wdata_*；OUT 用**授权时锁存**的数据
  //   （多未完成下 AW 可能延后若干拍才发出，不能再依赖请求方持续保持 out_wr_data）
  logic [DATA_W-1:0]   wr_data_q;
  logic [DATA_W/8-1:0] wr_strb_q;
  logic [DATA_W-1:0]   wr_data_comb;
  logic [DATA_W/8-1:0] wr_strb_comb;

  // ---- 写上下文 FIFO（多未完成的核心）--------------------------------------------
  //   每笔 burst 在 AW 握手时入队 {is_sc, final, tag}；B 握手时按序出队并回 done。
  //   AXI 规则：同一 AWID 的 B 必须按序返回（本模块 awid 恒 0）⇒ 简单 FIFO 即可对齐归属。
  localparam int WR_FIFO_D  = 16;
  localparam int WR_FIFO_PW = 4;
  localparam int WR_FIFO_CW = 5;
  logic  wr_ctx_is_sc [0:WR_FIFO_D-1];
  logic  wr_ctx_final [0:WR_FIFO_D-1];
  logic [1:0] wr_ctx_tag [0:WR_FIFO_D-1];      // A2：每项来源引擎（SC 的数据/完成回送用）
  // ③-2（§5.7）：写上下文随 wr_fifo 条目（在 AW 入队时记录）—— 让写侧不再依赖"读上下文"
  logic [63:0] wr_ctx_addr [0:WR_FIFO_D-1];
  logic [1:0]  wr_ctx_sela [0:WR_FIFO_D-1];
  logic [4:0]  wr_ctx_lane [0:WR_FIFO_D-1];
  logic        wr_ctx_2b   [0:WR_FIFO_D-1];
  // ★SC多笔预备（§15.6 第 1 步）：把**本条的写数据/字节使能**也存进写上下文 FIFO。
  //   现在只是"存着不用"（单拍模式下写数据在 AW 拍由 wr_data_comb 直接锁进 m_axi_wdata），
  //   因此对既有行为**完全惰性**；下一 步把 AW 的数据来源改成 wr_ctx_wd[rp] 后，
  //   SC 的写数据就与 live `sc_wd_*_q` 解耦 ⇒ 才可能多笔在飞。
  logic [DATA_W-1:0]   wr_ctx_wd [0:WR_FIFO_D-1];
  logic [DATA_W/8-1:0] wr_ctx_ws [0:WR_FIFO_D-1];
  logic [WR_FIFO_PW-1:0] wr_fifo_wp, wr_fifo_rp;
  //  ★§160：独立的 B 回收计数（AW 已发、B 未回）
  //    为什么需要它：§160 把非 SC 写的 wr_fifo 出队提前到「W 完成」（posted），
  //    B 回来时 wr_fifo 可能已经空了 ⇒ 原孤儿 B 判据 `b_hs && wr_empty` 会误报 ERR_AXI
  //    （A 档实测：ERR 从 0 变 1，而 RRESP_ERR/BRESP_ERR 都是 0，从机没报错）。
  //    正确做法：数据通路 FIFO 与 B 回收各记各的账 —— 这个计数器只统计
  //    「AW 已握手、B 尚未返回」的笔数，与 wr_fifo 的进出无关。
  logic [WR_FIFO_PW:0]   b_pending;
  logic [WR_FIFO_CW-1:0] wr_fifo_cnt;
  wire   aw_hs    = m_axi_awvalid && m_axi_awready;
  wire   b_hs     = m_axi_bvalid  && m_axi_bready;
  wire   wr_empty = (wr_fifo_cnt == '0);
  wire   wr_full  = (wr_fifo_cnt == WR_FIFO_CW'(WR_FIFO_D));
  wire  [1:0] wr_ctx_sel = wr_empty ? sc_tag_q : wr_ctx_tag[wr_fifo_rp];   // A2：当前写出项来源引擎

  // ---- SC 写数据组装（按"当前写出项"取对应引擎的写数据）--------------------------
  //   写数据字节通道对齐（A3.4.3）：beat0 在 lane_lo、beat1 在 lane_hi（随地址进位回绕）
  logic [DATA_W-1:0]   sc_wd_lo, sc_wd_hi;
  logic [DATA_W/8-1:0] sc_ws_lo, sc_ws_hi;
  always_comb begin
    sc_wd_lo = {DATA_W{1'b0}};
    sc_ws_lo = {DATA_W/8{1'b0}};
    sc_wd_hi = {DATA_W{1'b0}};
    sc_ws_hi = {DATA_W/8{1'b0}};
    sc_wd_lo[sc_off_lo +: 32] = sc_wdata_lo[(int'(wr_ctx_sel) * 32) +: 32];
    sc_ws_lo[sc_lane_q  +: 4] = (sc_sel_q == 2'd1) ? 4'h0 : 4'hF;
    sc_wd_hi[sc_off_hi +: 32] = sc_wdata_hi[(int'(wr_ctx_sel) * 32) +: 32];
    sc_ws_hi[sc_lane_hi +: 4] = (sc_sel_q == 2'd0) ? 4'h0 : 4'hF;
  end
  // ★PRL（关键修复）：SC 写数据必须**按本笔 SC 自己的 tag 快照**，不能在 AW/W 拍才组合读
  //   `sc_wd_lo/hi`（它按 `wr_ctx_sel` = 写 FIFO 队首选引擎）。原因：有 B 延迟时 SC 写会被排到
  //   几十拍后，而引擎的 `sc_wdata_*` 会随新到达事件漂移（引擎要到 B 才释放）⇒ 写回的是**漂移值**
  //   （实测签名：同一 8B 的 lo+hi 各自精确取负、约 3.8% 事务、只在 B_LAT≥20 出现）。
  //   隔离 TB（mux + 从机，SC/EV/APS 全都有）在 B_LAT=20 下 14/14 PASS ⇒ 说明必须"引擎参与"
  //   才能复现，即问题就在 `sc_rd_val` → 引擎更新 wdata → 写回 这段窗口。
  //   SC 恒单笔在飞 ⇒ 一对快照寄存器足够（无需 per-entry）。
  logic [DATA_W-1:0]   sc_wd_lo_q, sc_wd_hi_q;
  logic [DATA_W/8-1:0] sc_ws_lo_q, sc_ws_hi_q;
  logic                sc_rd_val_q;
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      sc_rd_val_q <= 1'b0;
      sc_wd_lo_q  <= {DATA_W{1'b0}};
      sc_wd_hi_q  <= {DATA_W{1'b0}};
      sc_ws_lo_q  <= {DATA_W/8{1'b0}};
      sc_ws_hi_q  <= {DATA_W/8{1'b0}};
    end else begin
      sc_rd_val_q <= sc_rd_val;              // 引擎在本沿之后才把新值写进 sc_wdata_*（NBA）
      if (sc_rd_val_q) begin
        sc_wd_lo_q <= {DATA_W{1'b0}};
        sc_wd_hi_q <= {DATA_W{1'b0}};
        sc_ws_lo_q <= {DATA_W/8{1'b0}};
        sc_ws_hi_q <= {DATA_W/8{1'b0}};
        sc_wd_lo_q[sc_off_lo +: 32] <= sc_wdata_lo[(int'(sc_tag_q) * 32) +: 32];
        sc_ws_lo_q[sc_lane_q  +: 4] <= (sc_sel_q == 2'd1) ? 4'h0 : 4'hF;
        sc_wd_hi_q[sc_off_hi +: 32] <= sc_wdata_hi[(int'(sc_tag_q) * 32) +: 32];
        sc_ws_hi_q[sc_lane_hi +: 4] <= (sc_sel_q == 2'd0) ? 4'h0 : 4'hF;
      end
    end
  end
  always_comb begin
    if (wr_is_sc) begin
      wr_data_comb = sc_wr_beat ? sc_wd_hi_q : sc_wd_lo_q;   // ★ 用本笔快照
      wr_strb_comb = sc_wr_beat ? sc_ws_hi_q : sc_ws_lo_q;
    end else begin
      wr_data_comb = wr_data_q;
      wr_strb_comb = wr_strb_q;
    end
  end

  // ---- 写上下文 FIFO（多未完成的核心）--------------------------------------------
  //   每笔 burst 在 AW 握手时入队 {is_sc, final}；B 握手时按序出队并回 done。
  //   AXI 规则：同一 AWID 的 B 必须按序返回（本模块 awid 恒 0）⇒ 简单 FIFO 即可对齐归属。
  //   final=1 表示"该请求的最后一笔"：SC 跨 4KB 退化为两笔单 beat 时，第一笔 final=0
  //   （其 B 不回 done），第二笔 final=1 才回 sc_done。
  // （A2-2b：写上下文 FIFO 声明已上移到 wr_data_comb 之前 —— 见上方"写上下文 FIFO"）
  wire   wr_final = wr_is_sc ? (sc_2b_q || sc_wr_beat) : 1'b1;

  //  ★★§160（2026-10-31）：非 SC 输出写的完成提前到「W 最后一拍被接受」，**不等 B**
  //
  //    问题（整板实测，1/10 规模）：gnt=72,271 / done=72,256，差值恒为 15
  //    ⇒ 有 15 笔写的 B 响应永远不回来 ⇒ wr_fifo_cnt / owner_cnt 双双卡在 15
  //    ⇒ out_owner_empty 恒假 ⇒ quant_done 不成立 ⇒ tstate 死在 T_SCANQUANT。
  //
  //    为什么可以不等 B：
  //      AXI 写本身是 **posted** 语义 —— AW/W 被从机接受即视为「已提交」，
  //      B 只是「错误上报」通道（BRESP），不改变数据可见性顺序。
  //      而 §L958 已证明**非 SC 输出写是单拍 burst**（wr_final 恒 1），
  //      所以「那一拍 W 握手成功」= 整笔写完成，等价且更早。
  //
  //    与既有的 `SC_DONE_AT_W` 宏的区别（为什么这里不用那个宏）：
  //      那个宏把 **SC 写**也提前到 W 完成，注释里明确警告「下一笔 SC 读可能
  //      在上一笔写还在途时发出 ⇒ 依赖同 ID 写后读定序」，属高风险。
  //      本条**只对非 SC 写**（event_out / ldr_out）生效 —— 输出写与后续读
  //      无数据依赖，提前完成是安全的。SC 写仍走 b_hs（保持原语义）。
  //
  //    出队去重：wr_pop 二选一（SC 等 B、非 SC 等 W），避免同一项减两次计数。
  wire   out_w_final_hs = (wr_st == W_W) && m_axi_wvalid && m_axi_wready && m_axi_wlast
                        && !wr_empty && !wr_ctx_is_sc[wr_fifo_rp];
  wire   wr_pop = (b_hs && !wr_empty &&  wr_ctx_is_sc[wr_fifo_rp])   // SC：等 B（原语义）
               || out_w_final_hs;                                    // 非 SC：W 完成即出队
  // FSM 本拍"选中 SC 写"（与 W_IDLE 分支条件逐字一致）——用于一次性消费 sc_wr_pending
  //   ★注意：USE_NATIVE_PL=1 时 SC 写回由 native 写机消费，AXI 写机不得再把
  //   sc_wr_pending 清掉（否则 native 永远选不到 ⇒ 实测读到了数据但从不写回）。
  wire   sc_issue = (wr_st == W_IDLE) && !wr_full && sc_wr_pending && !USE_NATIVE_PL;

  assign out_wr_gnt = (wr_st == W_IDLE) && !sc_wr_pending && out_wr_req && !out_req_seen && !wr_full;

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      wr_st       <= W_IDLE;
      m_axi_awvalid <= 1'b0;
      m_axi_wvalid  <= 1'b0;
      m_axi_wlast   <= 1'b0;
      wr_is_sc    <= 1'b0;
      wr_addr_q   <= 64'h0;
      wr_data_q   <= '0;
      wr_strb_q   <= '0;
      wr_size_q   <= 3'd0;
      sc_wr_beat  <= 1'b0;
      sc_2b_q     <= 1'b0;
      wr_burst_q  <= 8'd0;
      wr_bcnt_q   <= 8'd0;
      wr_zero_q   <= 1'b0;
      out_req_seen<= 1'b0;
    end else begin
      // ★ 上板/动态复现（2026-10-21，连续写 32 笔只发出 1 笔）：原来只在 req 掉低时清，
      //   而量化器把 wr_req 持续拉高（写 FIFO 常非空）⇒ 之后永久不再接受。
      //   改为：本笔 OUT 写**完成**（WLAST 握手）即清 ⇒ req 持续为高也能逐笔发放。
      if (wlast_done_q && !wr_is_sc) out_req_seen <= 1'b0;
      else if (!out_wr_req)          out_req_seen <= 1'b0;
      wlast_done_q <= m_axi_wvalid && m_axi_wready && m_axi_wlast;

      case (wr_st)
        // ------------------------------------------------ 写仲裁（SC 优先；FIFO 未满即可发）
        W_IDLE: begin
          if (!wr_full) begin
            if (sc_wr_pending && !USE_NATIVE_PL) begin   // native 开启时 SC 走 ui_wr_*（见文末 native 写机）
              wr_is_sc   <= 1'b1;
              wr_addr_q  <= sc_addr_q;
              wr_size_q  <= 3'd2;
              sc_wr_beat <= 1'b0;
              sc_2b_q    <= sc_2beat_ok;          // ★ 锁存"是否 2 beat 合并"，供 AW/W 阶段使用
              wr_st      <= W_AW;
            end else if (out_wr_req && !out_req_seen && !(USE_NATIVE_PL && out_wr_zero)) begin
              // ★WP5：CLEAR（out_wr_zero）在 USE_NATIVE_PL=1 时交给下面的 native 写机，
              //   不再走 AXI AW/W；USE_NATIVE_PL=0 时条件恒真 ⇒ 行为与基线逐位一致。
              wr_is_sc   <= 1'b0;
              wr_addr_q  <= out_wr_addr;
              wr_data_q  <= out_wr_data;
              wr_strb_q  <= out_wr_strb;
              wr_size_q  <= 3'($clog2(BEAT_BYTES));
              // ★ WP1：锁存 burst 形态（单拍时 burst=0 ⇒ 现有行为逐位不变）
              wr_burst_q <= out_wr_beats - 8'd1;
              wr_zero_q  <= out_wr_zero;
              out_req_seen <= 1'b1;
              wr_st      <= W_AW;
            end
          end
        end

        // ------------------------------------------------ AW（单 beat）
        //   ★ 上板实测（2026-10-20）：**写上下文 FIFO 满时必须不发 AW**。
        //     原实现无条件拉 awvalid，而记账被 `aw_hs && !wr_full` 丢弃 ⇒ 该笔写的 B
        //     回来时无上下文（孤儿 B）⇒ axi_err_code=ERR_AXI 且 wr_fifo_cnt 永久错位 ⇒ 死锁。
        //     触发条件就是真实 HP0 的长 B 响应（实测最坏 2047 拍）：
        //     仿真 +DDR_B_LAT=2000 可稳定复现（accepted 卡在 98330 后 timeout）。
        W_AW: begin
          if (!wr_full) begin                      // 有记账空间才发 AW ✓
            m_axi_awaddr  <= wr_addr_q;
            m_axi_awlen   <= wr_is_sc ? ((sc_2b_q) ? 8'd1 : 8'd0) : wr_burst_q;
            m_axi_awsize  <= wr_size_q;
            m_axi_awvalid <= 1'b1;
            if (m_axi_awvalid && m_axi_awready) begin
              m_axi_awvalid <= 1'b0;
              // ★ WP1：多拍全零写（清零）时，数据/strb 由本模块生成（恒 0 / 恒 1）
              m_axi_wdata   <= wr_multi ? '0 : wr_data_comb;   // beat0（SC：引擎已更新 wdata）
              m_axi_wstrb   <= wr_multi ? {DATA_W/8{1'b1}} : wr_strb_comb;
              m_axi_wlast   <= wr_multi ? 1'b0 : ~(wr_is_sc && sc_2b_q);
              m_axi_wvalid  <= 1'b1;
              wr_bcnt_q     <= wr_burst_q;        // 剩余待发拍数（不含当前拍）
              wr_st         <= W_W;
            end
          end
        end

        // ------------------------------------------------ W（最多 2 拍：仅 SC 合并路径）
        W_W: begin
          if (m_axi_wvalid && m_axi_wready) begin
            if (wr_is_sc && sc_2b_q && !sc_wr_beat) begin
              m_axi_wdata <= sc_wd_hi;            // beat1 = hi（末拍），wvalid 保持 → 连发
              m_axi_wstrb <= sc_ws_hi;
              m_axi_wlast <= 1'b1;
              sc_wr_beat  <= 1'b1;
            end else if (wr_is_sc && !sc_2b_q && !sc_wr_beat) begin
              // SC 跨 4KB：第 2 笔独立单 beat（**不等 B**，直接接着发）
              sc_wr_beat   <= 1'b1;
              wr_addr_q    <= sc_addr_p4;
              m_axi_wvalid <= 1'b0;
              m_axi_wlast  <= 1'b0;
              wr_st        <= W_AW;
            end else if (wr_multi) begin
              // ★ WP1：多拍全零写（清零）——本拍已被接收，继续发后续拍（全 0 / strb 全 1）
              if (wr_bcnt_q != 8'd0) begin
                wr_bcnt_q   <= wr_bcnt_q - 8'd1;
                m_axi_wdata <= '0;
                m_axi_wstrb <= {DATA_W/8{1'b1}};
                m_axi_wlast <= (wr_bcnt_q == 8'd1);   // 下一拍是末拍？
              end else begin
                m_axi_wvalid <= 1'b0;
                m_axi_wlast  <= 1'b0;
                wr_st        <= W_IDLE;              // 末拍已发完 ⇒ 收尾（B 由写上下文 FIFO 回收）
              end
            end else begin
              m_axi_wvalid <= 1'b0;
              m_axi_wlast  <= 1'b0;
              wr_st        <= W_IDLE;             // 发放完成即回 IDLE（不等 B）→ 可继续收下一笔
            end
          end else if (wlast_done_q && m_axi_wvalid) begin
            /* ★ 上板实测（2026-10-20）：SC 2-beat 的**末拍已握手**（sc_wr_beat=1）后，
             *   原实现仍保持 wvalid=1、要再等一次 wready 才进上面 else 清零；
             *   而真实 HP0 在收到 WLAST 后会撤掉 wready ⇒ 永远等不到 ⇒ 卡死 W_W
             *   （板上证据：dbg=0x6140 → tstate=T_SCANQUANT / wr_st=W_W / wr_empty=0，
             *    ACCEPTED 已正确=48562、MAX 只到 3912、随后 BUSY 永挂）。
             *   这里在末拍握手后的下一拍**无条件收尾**（B 由 wr_fifo 记账）。 */
            m_axi_wvalid <= 1'b0;
            m_axi_wlast  <= 1'b0;
            wr_st        <= W_IDLE;
          end
        end

        default: wr_st <= W_IDLE;
      endcase
    end
  end

  // ---- 写上下文 FIFO 指针/计数（AW 入队 / B 出队）--------------------------------------
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      wr_fifo_wp  <= '0;
      wr_fifo_rp  <= '0;
      wr_fifo_cnt <= '0;
      b_pending   <= '0;        // ★§160：新增计数器必须复位（不变式 6）
      // ③-2 ⚠：新增数组必须复位（此前三次失败均因 X 传播 ✗）
      for (int i = 0; i < WR_FIFO_D; i++) begin
        wr_ctx_is_sc[i] <= 1'b0;
        wr_ctx_final[i] <= 1'b0;
        wr_ctx_tag[i]   <= 2'd0;
        wr_ctx_addr[i]  <= 64'd0;
        wr_ctx_sela[i]  <= 2'd0;
        wr_ctx_lane[i]  <= 5'd0;
        wr_ctx_2b[i]    <= 1'b0;
        wr_ctx_wd[i]    <= {DATA_W{1'b0}};
        wr_ctx_ws[i]    <= {DATA_W/8{1'b0}};
      end
    end else begin
      if (aw_hs && !wr_full) begin
        wr_ctx_is_sc[wr_fifo_wp] <= wr_is_sc;
        wr_ctx_final[wr_fifo_wp] <= wr_final;
        wr_ctx_tag[wr_fifo_wp]   <= sc_tag_q;          // A2：记录来源（SC 项有效）
        // ③-2：记录本笔写的上下文（地址/通道选择/lane/是否 2-beat）
        wr_ctx_addr[wr_fifo_wp]  <= wr_addr_q;
        wr_ctx_sela[wr_fifo_wp]  <= sc_sel_q;
        wr_ctx_lane[wr_fifo_wp]  <= sc_lane_q;
        wr_ctx_2b[wr_fifo_wp]    <= sc_2beat_ok;
        // ★SC多笔预备：本条的写数据/字节使能一并入队（此刻 wr_data_comb 正是本拍要发的值）
        wr_ctx_wd[wr_fifo_wp]    <= wr_data_comb;
        wr_ctx_ws[wr_fifo_wp]    <= wr_strb_comb;
        wr_fifo_wp               <= wr_fifo_wp + 1'b1;
      end
      //  ★§160：出队用 wr_pop（SC 等 B、非 SC 等 W），不再统一用 b_hs
      if (wr_pop) wr_fifo_rp <= wr_fifo_rp + 1'b1;
      wr_fifo_cnt <= wr_fifo_cnt
                   + ((aw_hs && !wr_full) ? 1'b1 : 1'b0)
                   - (wr_pop              ? 1'b1 : 0);
      //  ★§160：B 回收独立记账（与 wr_fifo 解耦，供孤儿 B 判据使用）
      b_pending <= b_pending
                 + ((aw_hs && !wr_full) ? 1'b1 : 0)
                 - (b_hs                 ? 1'b1 : 0);
    end
  end

  // ---- B 回收：按序出队；仅"最后一笔"回 done（bready 恒 1，永不停收）--------------------
  //   Fix A（+define+SC_DONE_AT_W）：SC 完成提前到"最后一拍 W 被接受"，**不等 B**。
  //     收益：把写侧 B 往返从"每事件关键路径"上摘掉（延迟注入实测 1.04 ms/拍）。
  //     配套：top 的 ev_done_w 增加 (mux_outstanding == 0) 排水护栏 —— 保证扫描开始前写已到从设备。
  //     代价/风险：下一笔 SC 读可能在上一笔写还在途时发出 ⇒ 依赖"同 ID 写后读（RAW）定序"。
`ifdef SC_DONE_AT_W
  wire sc_final_w_hs = (wr_st == W_W) && wr_is_sc && sc_wr_beat && m_axi_wvalid && m_axi_wready;
`endif
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      sc_done      <= 1'b0;
      sc_done_tag  <= 2'd0;
      out_wr_done  <= 1'b0;
    end else begin
      sc_done      <= 1'b0;
      out_wr_done  <= 1'b0;
      // ★WP5：native 写的完成（posted，ui_wr_commit）也作为 OUT 写完成上报
      if (ui_clr_done) out_wr_done <= 1'b1;
      // ★WP5：SC 写回（native，lo+hi 两笔）完成 → 回送 sc_done + 来源 tag
      if (ui_sc_done) begin
        sc_done     <= 1'b1;
        sc_done_tag <= sc_tag_q;
      end
`ifdef SC_DONE_AT_W
      if (sc_final_w_hs) begin
        sc_done     <= 1'b1;                               // 最后一拍 W 被接受即完成（不等 B）
        sc_done_tag <= wr_empty ? sc_tag_q : wr_ctx_tag[wr_fifo_rp];   // A2：按队首来源回送
      end
`endif
      //  ★§160：非 SC 输出写的完成改用 out_w_final_hs（W 完成，posted）
      //    SC 写仍走 b_hs（保持原语义，避免 SC 的写后读定序风险）
      if (out_w_final_hs) out_wr_done <= 1'b1;               // 非 SC：W 最后一拍被接受
      if (b_hs && !wr_empty && wr_ctx_final[wr_fifo_rp] && wr_ctx_is_sc[wr_fifo_rp]) begin
        sc_done     <= 1'b1;
        sc_done_tag <= wr_ctx_tag[wr_fifo_rp];               // A2：按该项目来源回送
      end
    end
  end

  // ==========================================================================
  //  EV 旁路 FIFO 指针/计数（单一驱动源）
  // ==========================================================================
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      ev_wr  <= 4'd0;
      ev_rd  <= 4'd0;
      ev_cnt <= 5'd0;
    end else begin
      if (ev_en) begin
        ev_buf_d[ev_wr] <= r_data_e;                        // 入队（整段余量由 ev_room_ok 保证）
        ev_buf_l[ev_wr] <= ifq_hlast && (ifq_hbeats == 19'd1);
        ev_buf_v[ev_wr] <= 1'b1;
        ev_wr           <= ev_wr + 4'd1;
      end
      if (ev_de) begin
        ev_rd           <= ev_rd + 4'd1;
        ev_buf_v[ev_rd] <= 1'b0;
      end
      if (ev_en && !ev_de)      ev_cnt <= ev_cnt + 3'd1;
      else if (ev_de && !ev_en) ev_cnt <= ev_cnt - 3'd1;
    end
  end

  // ==========================================================================
  //  跨机握手标志（单一驱动源：避免读机/写机同时赋值导致多驱动）
  // ==========================================================================
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      sc_wr_pending <= 1'b0;
    end else begin
      // ★★多笔在飞：`sc_busy` 已改为 wire（= sc_q_cnt != '0），此处不再赋值。
      //   队列指针/计数的**出队**在读机受理块内统一维护（同一 always_ff，避免多驱动）。
      // sc_wr_pending：读机完成 SC 读 → 置位；**写机一旦启动写回即清零（一次性消费）**。
      //   若用 sc_done 清零，写机回到 W_IDLE 时 pending 尚未落下 → 重复启动同一笔 RMW
      //   （实测 done=120712 > gnt=93106，且第二次写用了 top 已切换的另一个引擎的数据）。
      // 一次性消费：仅当 FSM **真正选中** SC 写时清除。
      //   不能用 wr_st == W_AW —— OUT 写同样经过 W_AW，会把刚落下的 SC 写请求误清，
      //   导致该笔 SC 永不写回、sc_busy 永不释放 → 读机拒绝新 SC → 死锁
      //   （多未完成改造后 W_AW 出现更频繁，该竞态必现）。
      if (sc_rd_val)      sc_wr_pending <= 1'b1;
      else if (sc_issue || ui_issue) sc_wr_pending <= 1'b0;   // native 路径也要一次性消费
    end
  end

  // ==========================================================================
  //  状态与错误汇总
  // ==========================================================================
  // 写侧在途 = 已发出但 B 未回的 burst（FIFO 占用）+ 正在发放的这笔（保守计 1）
  //   —— drain_ok 依赖本计数：漏计会让"切面/中止"在写未落地时提前成立（跨窗污染）
  // ★ WP0：读侧在途必须计入 **IFQ 条目数**（原来只计 rd_st != R_IDLE）——
  //   读侧放开多笔在飞后，单看 rd_st 会漏计在飞 burst；且 IFQ 残留条目必须让 drain_ok
  //   一直为假（否则切面时仍有读在途 ⇒ 下一窗读到旧面数据）。
  assign outstanding_cnt = ((rd_st != R_IDLE) ? 32'd1 : 32'd0)
                         + 32'(ifq_cnt)
                         + 32'(wr_fifo_cnt)
                         + ((wr_st == W_AW) ? 32'd1 : 32'd0);

  // 首错现场：第一笔非 OKAY 响应的地址与方向（只记第一次）
  logic [63:0] err_addr_q;
  logic [2:0]  err_info_q;
  assign axi_err_addr = err_addr_q;
  assign axi_err_info = err_info_q;

  // ★ 上板定位用：错误子码分别计数（哪个先发生、发生几次）
  logic [7:0] orphan_b_cnt, bresp_err_cnt, rresp_err_cnt;
  assign axi_err_sub = {8'd0, rresp_err_cnt, bresp_err_cnt, orphan_b_cnt};

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      orphan_b_cnt  <= 8'd0;
      bresp_err_cnt <= 8'd0;
      rresp_err_cnt <= 8'd0;
      err_addr_q <= 64'd0;
      err_info_q <= 3'd0;
    end else begin
      if (b_hs && wr_empty)                                   orphan_b_cnt  <= orphan_b_cnt  + 8'd1;
      if (m_axi_bvalid && (m_axi_bresp != 2'b00))             bresp_err_cnt <= bresp_err_cnt + 8'd1;
      if (m_axi_rvalid && (m_axi_rresp != 2'b00))             rresp_err_cnt <= rresp_err_cnt + 8'd1;
      // 只记第一笔：写方向记当前 AW 上下文地址，读方向记当前 AR 地址
      if (!err_info_q[2]) begin
        if (m_axi_bvalid && (m_axi_bresp != 2'b00)) begin
          err_addr_q <= wr_addr_q;  err_info_q <= 3'b111;
        end else if (m_axi_rvalid && (m_axi_rresp != 2'b00)) begin
          err_addr_q <= ar_addr_q;  err_info_q <= 3'b101;
        end
      end
    end
  end

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) axi_err_code <= 4'd0;
    else begin
      if (m_axi_bvalid && (m_axi_bresp != 2'b00)) axi_err_code <= `ERR_AXI;
      if (m_axi_rvalid && (m_axi_rresp != 2'b00)) axi_err_code <= `ERR_AXI;
      //  ★§160：孤儿 B 判据改用独立的 b_pending，不能用 wr_empty
    //    因为 §160 后 wr_fifo 在「W 完成」就出队（posted），B 回来时 FIFO 可能已空 ⇒
    //    用 wr_empty 会误报（A 档实测 ERR 0->1，而从机 BRESP_ERR=0）。
    if (b_hs && (b_pending == '0))              axi_err_code <= `ERR_AXI;   // 真正的无上下文 B
    end
  end

  // ================================================================ native 出口占位
  //   阶段说明（台账 §23）：端口已开出并把输出静态置零，输入不使用 ⇒ 行为中性。
  //   第 A 步（写侧）落地时只需改三处，行号即当前文件位置：
  //     1) W_IDLE 受理分支（约 758-765 行）：out_wr_zero（CLEAR）与 SC 写回改走 ui_wr_*；
  //     2) W_AW/W_W（约 780-815 行）：native 分支不再仲裁 AXI AW/W；
  //     3) 完成产生处（约 892-918 行）：native 写用 ui_wr_commit 产生 sc_done / out_wr_done。
  //   开关 USE_NATIVE_PL 置 0 时与当前基线逐拍一致（可做 A/B 对照）。
  // ---------------- native 写机（WP5 第 A 步：CLEAR 先行）----------------
  //   USE_NATIVE_PL=0 时 ui_st 恒为 UI_IDLE、全部输出为 0 ⇒ 与基线逐位一致。
  //   置 1 后：CLEAR 的 addr/beats 交给 mig_ui_master（它做 512B 行组装 + mask），
  //   完成事件用 ui_wr_commit（posted），不再等 AXI 的 B。
  typedef enum logic [1:0] { UI_IDLE, UI_REQ, UI_STREAM, UI_WAITC } ui_st_e;
  ui_st_e     ui_st;
  logic       ui_seen;
  logic [7:0] ui_bcnt;
  logic [DATA_W-1:0]   ui_d_q;       // 本拍数据（CLEAR=0；SC=sc_wd_lo/hi_q）
  logic [DATA_W/8-1:0] ui_s_q;       // 本拍字节使能
  logic                ui_is_sc;     // 本笔事务来自 SC
  logic                ui_ph;        // SC：0=lo，1=hi
  // ui_clr_done / ui_sc_done / ui_issue 已在写机声明处定义（完成产生块更早引用）

  //   ★必须等写数据/字节使能的快照就绪（sc_snap_v）：快照在 sc_rd_val_q 那一沿才写入，
  //     若在 sc_rd_val 当拍就选，会取到全 0（实测 mask 全 1、一个字节都没写）。
  wire ui_pick_sc  = USE_NATIVE_PL && (ui_st == UI_IDLE) && sc_wr_pending && !ui_seen && sc_snap_v;
  wire ui_pick_clr = USE_NATIVE_PL && (ui_st == UI_IDLE) && out_wr_req && out_wr_zero && !ui_seen;
  assign ui_issue  = ui_pick_sc;

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      ui_st       <= UI_IDLE;
      ui_seen     <= 1'b0;
      ui_bcnt     <= 8'd0;
      ui_d_q      <= '0;
      ui_s_q      <= '0;
      ui_is_sc    <= 1'b0;
      ui_ph       <= 1'b0;
      ui_clr_done <= 1'b0;
      ui_sc_done  <= 1'b0;
      ui_wr_req   <= 1'b0;
      ui_wr_addr  <= '0;
      ui_wr_beats <= 8'd0;
    end else begin
      ui_clr_done <= 1'b0;
      ui_sc_done  <= 1'b0;
      if (!USE_NATIVE_PL) begin
        ui_st     <= UI_IDLE;
        ui_seen   <= 1'b0;
        ui_wr_req <= 1'b0;
      end else case (ui_st)
        UI_IDLE: begin
          ui_wr_req <= 1'b0;
          if (ui_pick_sc) begin
            // SC 写回 lo：单拍写（SC_SINGLE_BEAT=1），数据用读回后一拍按 tag 采的快照
            ui_is_sc    <= 1'b1;
            ui_ph       <= 1'b0;
            ui_wr_addr  <= sc_addr_q;
            ui_wr_beats <= 8'd0;
            ui_bcnt     <= 8'd0;
            ui_d_q      <= sc_wd_lo_q;
            ui_s_q      <= sc_ws_lo_q;
            ui_wr_req   <= 1'b1;
            ui_st       <= UI_REQ;
          end else if (ui_pick_clr) begin
            ui_is_sc    <= 1'b0;
            ui_wr_addr  <= out_wr_addr;
            ui_wr_beats <= out_wr_beats - 8'd1;
            ui_bcnt     <= out_wr_beats - 8'd1;
            ui_d_q      <= '0;
            ui_s_q      <= {DATA_W/8{1'b1}};
            ui_seen     <= 1'b1;
            ui_wr_req   <= 1'b1;
            ui_st       <= UI_REQ;
          end else if (!out_wr_req) begin
            ui_seen <= 1'b0;
          end
        end
        UI_REQ: begin
          if (ui_wr_ack) begin
            ui_wr_req <= 1'b0;
            ui_st     <= UI_STREAM;
          end
        end
        UI_STREAM: begin
          // 数据/strb 在 REQ→STREAM 前已锁进 ui_d_q/ui_s_q；last 必须与当前拍同拍
          // （做成寄存器会晚一拍 ⇒ 最后一行不冲刷，实测只发 7 条命令）。
          if (ui_wr_ready) begin
            if (ui_bcnt == 8'd0) ui_st   <= UI_WAITC;
            else                 ui_bcnt <= ui_bcnt - 8'd1;
          end
        end
        UI_WAITC: begin
          if (ui_wr_commit) begin
            if (ui_is_sc && !ui_ph) begin        // lo 完成 → 接着发 hi（跨 4KB）
              ui_ph       <= 1'b1;
              ui_wr_addr  <= sc_addr_p4;
              ui_bcnt     <= 8'd0;
              ui_d_q      <= sc_wd_hi_q;
              ui_s_q      <= sc_ws_hi_q;
              ui_wr_req   <= 1'b1;
              ui_st       <= UI_REQ;
            end else if (ui_is_sc) begin         // hi 完成 → 整笔 SC 完成
              ui_sc_done <= 1'b1;
              ui_is_sc   <= 1'b0;
              ui_st      <= UI_IDLE;
            end else begin                        // CLEAR 完成
              ui_clr_done <= 1'b1;
              ui_seen     <= 1'b0;
              ui_st       <= UI_IDLE;
            end
          end
        end
        default: ui_st <= UI_IDLE;
      endcase
    end
  end

  // SC 写数据快照就绪标志（放在此处：sc_rd_val_q 已声明）
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n)         sc_snap_v <= 1'b0;
    else if (sc_rd_val_q) sc_snap_v <= 1'b1;
    else if (ui_issue)    sc_snap_v <= 1'b0;
  end

  assign ui_wr_valid = (ui_st == UI_STREAM);
  assign ui_wr_data  = ui_d_q;
  assign ui_wr_strb  = ui_s_q;
  assign ui_wr_last  = (ui_st == UI_STREAM) && (ui_bcnt == 8'd0);   // 与当前拍同拍

  // 读侧 native 通道驱动（第 B 步）：ui_rd_req/addr/beats 在读机里给出，
  //   ui_rd_ready 与 m_axi_rready 同一不变量（在飞数据必须可接收）。

  // ============================================================================
  // ★★【B-项1】EV 在飞条目计数 ev_inflight
  //   push：AR 握手且本笔 kind = K_EV（与 :588 的 ifq_kind 写入**同源表达式**，
  //         保证"计入的条目"与"实际入队的 kind"严格一致）
  //   pop ：IFQ 出队（正常 last 出队 或 IFQ_TMO 强制出队）且队首 kind = K_EV
  //   ★必须合并成**一次赋值**：同一拍既 pop 旧条目又 push 新条目时，
  //     两个 `<=` 会互相覆盖（`sc_rd_cnt` 已踩过这个坑）。
  //   ★用独立 always_ff：主状态机不碰 ev_inflight，避免多驱动。
  // ============================================================================
  /* ev_inflight 监视线（已停用：2 主口拆分 + DataMover 方案下不需要 EV 在飞计数）
  always_ff @(posedge clk or negedge reset_n) begin : ev_inflight_mon
    logic push, pop;
    if (!reset_n) begin
      ev_inflight <= 2'd0;
    end else begin
      // 与 :588 完全一致的 kind 判定
      push = ((m_axi_arvalid && m_axi_arready) || (ui_rd_req && ui_rd_ack))
             && (ar_src_iss_q == 2'd0) && (rd_kind_q == K_EV);
      // 与"正常出队(:684) + TMO 出队(:700)"完全一致的条件
      pop  = (!ifq_empty)
             && ( ( r_valid_e && (r_last_e || (ifq_hbeats == 19'd1)))
               || (!r_valid_e && (ifq_age >= IFQ_TMO[14:0])) )
             && (ifq_hkind == K_EV);
      ev_inflight <= ev_inflight + 2'(push) - 2'(pop);
    end
  end
  */

endmodule
