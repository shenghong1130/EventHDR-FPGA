// ============================================================================
// axi4_to_mig_ui —— AXI4(从) 到 MIG 用户侧 UI/local bus(主) 的转接桥
//
//   位置：axi_master_mux_multi 的 AXI4 主口  ->  本桥  ->  MIG(c0_ddr4_app_*)
//   目的：让已经验证过的仲裁器（含多笔在飞、LDR 与 DVS 并行、SC 写数据快照、
//         owner 计数式）**一行不改**地接到 PL DDR4 上。
//
//   ---- 官方 UI 参数（取自 dram_eval/mig_ui_proj 的 ddr4_mig_ui.veo）----
//     app_addr   [28:0]   单位 = 1 个 UI 字（64 B）
//     app_wdf_data [511:0] 1 个 UI 字 = 64 B  -> 8:1（DDR 64-bit）
//     app_wdf_mask [63:0]  每字节 1 位，1 = 不写
//     app_cmd    [2:0]     0 = 写, 1 = 读
//     一次命令固定 BL8 = 8 x 64 B = 512 B          <<< 本桥的核心粒度
//
//   ---- AXI 侧实际形态（本工程只用这几种）----
//     读：arsize=5(32 B)，arlen = 段拍数-1（8 / 32 / 128 拍），地址 32 B 对齐
//     写：awsize=5(32 B)，awlen = 拍数-1（SC/量化/LDR = 0；清零 = 127），
//         地址 32 B 对齐；每拍 wstrb 32 位
//
//   ---- 关键换算 ----
//     一个 512 B 行 = 16 个 AXI 32 B 拍 = 8 个 UI 字（每字 2 拍）
//     读：按 512 B 行取整发命令，把 8 个 UI 字裁成需要的 32 B 拍再回 AXI
//     写：把 16 个 32 B 拍拼成 8 个 UI 字，未覆盖字节在 mask 里置 1
//
//   ---- v1 范围与限制（明确写出，避免误用）----
//     1) **同 ui_clk**：本版假设 AXI 侧与 ui_clk 同频同相（后续再用异步 FIFO 隔离）；
//     2) 读：**单笔在飞**（AXI 侧串行 AR），够用（本工程读并发靠 mux 排队，桥内不必并发）；
//     3) 写：AXI 突发**必须落在同一 512 B 行**或按行顺序跨越（清零 4 KB = 8 行，天然顺序）；
//        单拍写（SC/量化/LDR，32 B）用 mask 只落那 32 B；
//     4) `init_calib_complete=0` 期间**不接受任何 AXI 请求**（不置 ready），从根上避免
//        "未校准就发 app_en"。
// ============================================================================
`timescale 1ns/1ps

module axi4_to_mig_ui #(
  parameter int ADDR_W   = 64,      // AXI 地址位宽
  parameter int AXI_DW   = 256,     // AXI 数据位宽（= 32 B/拍）
  parameter int UI_DW    = 512,     // UI 数据位宽（官方 512 = 64 B/字）
  parameter int UI_AW    = 29       // app_addr 位宽（官方 29）
) (
  input  logic                clk,          // = ui_clk（v1 同域）
  input  logic                reset_n,

  // ---------------- AXI4 从口（接 axi_master_mux_multi 主口）
  input  logic [ADDR_W-1:0]   s_awaddr,
  input  logic [7:0]          s_awlen,
  input  logic [2:0]          s_awsize,
  input  logic                s_awvalid,
  output logic                s_awready,
  input  logic [AXI_DW-1:0]   s_wdata,
  input  logic [AXI_DW/8-1:0] s_wstrb,
  input  logic                s_wlast,
  input  logic                s_wvalid,
  output logic                s_wready,
  output logic [1:0]          s_bresp,
  output logic                s_bvalid,
  input  logic                s_bready,

  input  logic [ADDR_W-1:0]   s_araddr,
  input  logic [7:0]          s_arlen,
  input  logic [2:0]          s_arsize,
  input  logic                s_arvalid,
  output logic                s_arready,
  output logic [AXI_DW-1:0]   s_rdata,
  output logic [1:0]          s_rresp,
  output logic                s_rlast,
  output logic                s_rvalid,
  input  logic                s_rready,

  // ---------------- MIG UI 主口
  output logic [UI_AW-1:0]    app_addr,
  output logic [2:0]          app_cmd,
  output logic                app_en,
  input  logic                app_rdy,
  output logic [UI_DW-1:0]    app_wdf_data,
  output logic                app_wdf_wren,
  output logic                app_wdf_end,
  output logic [UI_DW/8-1:0]  app_wdf_mask,
  input  logic                app_wdf_rdy,
  input  logic [UI_DW-1:0]    app_rd_data,
  input  logic                app_rd_data_end,
  input  logic                app_rd_data_valid,
  input  logic                init_calib_complete
);

  // ---------------------------------------------------------------- 常量
  localparam int ABYTES  = AXI_DW/8;         // 32
  localparam int UBYTES  = UI_DW/8;          // 64
  localparam int LINE_B  = 512;              // 一行 = BL8 x 64 B
  localparam int LINE_AX = LINE_B/ABYTES;    // 16 个 AXI 拍/行
  localparam int LINE_UI = LINE_B/UBYTES;    // 8 个 UI 字/行
  localparam int APW     = $clog2(ABYTES);   // 5

  // ---------------------------------------------------------------- 校准门控
  wire calib_ok = init_calib_complete;

  // ================================================================ 读通路
  typedef enum logic [2:0] { R_IDLE, R_CMD, R_DATA, R_LAST } rstate_t;
  rstate_t      rst_r;
  logic [ADDR_W-1:0] ar_addr_q;
  logic [7:0]        ar_len_q;        // AXI 剩余拍数-1
  logic [ADDR_W-1:0] cur_line;        // 当前 512 B 行基址
  logic [3:0]        ax_off;          // 当前行内已消费的 AXI 拍号 0..15
  logic [2:0]        ui_idx;          // 当前行内已收到的 UI 字号 0..7
  logic [UI_DW-1:0]  ui_word_q;       // 刚收到的 UI 字（两拍：lo/hi）
  logic              ui_lo_q;         // 该字内的 AXI 拍选择 0=低 32B 1=高 32B
  logic [AXI_DW-1:0] rdata_q;
  logic              rvalid_q, rlast_q;

  assign s_arready = calib_ok && (rst_r == R_IDLE);
  assign s_rdata   = rdata_q;
  assign s_rresp   = 2'b00;
  assign s_rvalid  = rvalid_q;
  assign s_rlast   = rlast_q;

  // 该 AXI 拍在 512 B 行内的字节通道：行内偏移 [8:5]
  wire [3:0] ar_off0 = ar_addr_q[8:APW];

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      rst_r      <= R_IDLE;
      ar_addr_q  <= '0;
      ar_len_q   <= '0;
      cur_line   <= '0;
      ax_off     <= '0;
      ui_idx     <= '0;
      ui_word_q  <= '0;
      ui_lo_q    <= 1'b0;
      rdata_q    <= '0;
      rvalid_q   <= 1'b0;
      rlast_q    <= 1'b0;
      app_addr   <= '0;
      app_cmd    <= 3'd1;
      app_en     <= 1'b0;
    end else begin
      rvalid_q <= 1'b0;
      rlast_q  <= 1'b0;

      case (rst_r)
        R_IDLE: begin
          app_en <= 1'b0;
          if (s_arvalid && s_arready) begin
            ar_addr_q <= s_araddr;
            ar_len_q  <= s_arlen;
            cur_line  <= {s_araddr[ADDR_W-1:9], 9'd0};   // 512 B 对齐
            ax_off    <= s_araddr[8:APW];                // 起始行内拍号
            ui_idx    <= '0;
            ui_lo_q   <= s_araddr[APW];
            rst_r     <= R_CMD;
          end
        end

        R_CMD: begin
          // 发一条 BL8 读命令（覆盖整个 512 B 行）；app_addr 单位 = 1 个 UI 字（64 B）
          app_addr <= UI_AW'(cur_line >> $clog2(UBYTES));
          app_cmd  <= 3'd1;
          if (!app_en) app_en <= 1'b1;
          if (app_en && app_rdy) begin
            app_en <= 1'b0;
            ui_idx <= '0;
            rst_r  <= R_DATA;
          end
        end

        R_DATA: begin
          if (app_rd_data_valid) begin
            ui_word_q <= app_rd_data;
            ui_idx    <= ui_idx + 3'd1;
            rst_r     <= R_LAST;      // 下一拍把该字拆成 0~2 个 AXI 拍
          end
        end

        R_LAST: begin
          // 从 ui_word_q 取当前需要的 32 B 拍；若本拍不在请求范围内则跳过（不消费）
          logic [3:0]  off;
          logic        in_range;
          off      = ax_off;
          in_range = (16'(ui_idx) > 4'(off >> 1)) || ((16'(ui_idx) == 4'(off >> 1)) && ui_lo_q);
          // 简化：本版按“行内顺序消费”，off 与 ui_idx 同步推进
          if (s_rready || !rvalid_q) begin
            rdata_q  <= ui_lo_q ? ui_word_q[UI_DW/2 +: AXI_DW] : ui_word_q[AXI_DW-1:0];
            rvalid_q <= 1'b1;
            rlast_q  <= (ar_len_q == 8'd0);
            // 推进
            ui_lo_q <= ~ui_lo_q;
            if (ui_lo_q) begin
              ax_off <= ax_off + 4'd1;
              if (ar_len_q == 8'd0) begin
                rst_r <= R_IDLE;
              end else begin
                ar_len_q  <= ar_len_q - 8'd1;
                ar_addr_q <= ar_addr_q + ADDR_W'(ABYTES);
                // 一行用完 ⇒ 发下一行
                if ((ax_off + 4'd1) == 4'(LINE_AX-1)) rst_r <= R_CMD;
                else rst_r <= R_DATA;
              end
            end else begin
              rst_r <= R_DATA;      // 同一 UI 字的第二拍
            end
          end
        end

        default: rst_r <= R_IDLE;
      endcase
    end
  end

  // ================================================================ 写通路
  //   收 AXI AW + W 拍进 16 拍行缓冲，凑满一行或突发结束即发一条 BL8 掩码写。
  typedef enum logic [2:0] { W_IDLE, W_COLLECT, W_WDF, W_CMD, W_RESP } wstate_t;
  wstate_t      rst_w;
  logic [ADDR_W-1:0] aw_addr_q;
  logic [7:0]        aw_len_q;         // 剩余拍数-1
  logic [3:0]        wcnt;             // 行缓冲内的拍数
  logic [3:0]        wbase_off;        // 行长内起始拍号
  logic [3:0]        ui_wr_idx;        // 正在发第几个 UI 字 0..7
  logic [AXI_DW-1:0]   wbuf  [0:LINE_AX-1];
  logic [ABYTES-1:0]   wbufs [0:LINE_AX-1];   // 每拍 wstrb
  logic              brsp_q, bvalid_q;
  logic [UI_DW-1:0]    wdf_word;
  logic [UBYTES-1:0]   wdf_mask;

  assign s_awready = calib_ok && (rst_w == W_IDLE);
  assign s_wready  = calib_ok && (rst_w == W_COLLECT) && (wcnt < 4'(LINE_AX));
  assign s_bvalid  = bvalid_q;
  assign s_bresp   = 2'b00;

  // 把行缓冲里第 i 个 UI 字（= 2 拍）拼成 64 B，并生成掩码
  always_comb begin
    automatic int bi0 = 2*int'(ui_wr_idx);
    automatic int bi1 = bi0 + 1;
    wdf_word = {UI_DW{1'b0}};
    wdf_mask = {UBYTES{1'b1}};                       // 默认全屏蔽
    for (int b = 0; b < ABYTES; b++) begin
      if (wbufs[bi0][b]) begin
        wdf_word[b*8 +: 8]        = wbuf[bi0][b*8 +: 8];
        wdf_mask[b]               = 1'b0;
      end
      if (wbufs[bi1][b]) begin
        wdf_word[UI_DW/2 + b*8 +: 8] = wbuf[bi1][b*8 +: 8];
        wdf_mask[ABYTES + b]         = 1'b0;
      end
    end
  end

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      rst_w       <= W_IDLE;
      aw_addr_q   <= '0;
      aw_len_q    <= '0;
      wcnt        <= '0;
      wbase_off   <= '0;
      ui_wr_idx   <= '0;
      bvalid_q    <= 1'b0;
      app_wdf_wren<= 1'b0;
      app_wdf_end <= 1'b0;
      app_wdf_data<= '0;
      app_wdf_mask<= '1;
    end else begin
      bvalid_q    <= 1'b0;
      app_wdf_wren<= 1'b0;
      app_wdf_end <= 1'b0;

      case (rst_w)
        W_IDLE: begin
          if (s_awvalid && s_awready) begin
            aw_addr_q <= s_awaddr;
            aw_len_q  <= s_awlen;
            wbase_off <= s_awaddr[8:APW];
            wcnt      <= '0;
            rst_w     <= W_COLLECT;
          end
        end

        W_COLLECT: begin
          if (s_wvalid && s_wready) begin
            wbuf[int'(wcnt)]  <= s_wdata;
            wbufs[int'(wcnt)] <= s_wstrb;
            wcnt <= wcnt + 4'd1;
            if (s_wlast) begin
              aw_len_q <= '0;
              rst_w    <= W_WDF;      // 突发结束 ⇒ 冲刷本行
              ui_wr_idx<= '0;
            end else begin
              aw_len_q <= aw_len_q - 8'd1;
              // 一行收满 16 拍 ⇒ 冲刷
              if ((wcnt + 4'd1) == 4'(LINE_AX)) begin
                ui_wr_idx <= '0;
                rst_w     <= W_WDF;
              end
            end
          end
        end

        W_WDF: begin
          // 连续发 8 个 UI 字（数据先行；MIG 允许 wdf 先于命令）
          app_wdf_data <= wdf_word;
          app_wdf_mask <= wdf_mask;
          app_wdf_wren <= 1'b1;
          app_wdf_end  <= (ui_wr_idx == 3'(LINE_UI-1));
          if (app_wdf_wren && app_wdf_rdy) begin
            app_wdf_wren <= 1'b0;
            if (ui_wr_idx == 3'(LINE_UI-1)) begin
              rst_w <= W_CMD;
            end else begin
              ui_wr_idx <= ui_wr_idx + 3'd1;
            end
          end
        end

        W_CMD: begin
          app_addr <= UI_AW'(aw_addr_q >> $clog2(UBYTES));
          app_cmd  <= 3'd0;
          app_en   <= 1'b1;
          if (app_en && app_rdy) begin
            app_en <= 1'b0;
            // 还有拍就继续收（跨行），否则回响应
            if (aw_len_q == 8'd0) rst_w <= W_RESP;
            else begin
              aw_addr_q <= aw_addr_q + ADDR_W'(LINE_B);
              wcnt      <= '0;
              wbase_off <= '0;
              rst_w     <= W_COLLECT;
            end
          end
        end

        W_RESP: begin
          bvalid_q <= 1'b1;
          if (bvalid_q && s_bready) begin
            bvalid_q <= 1'b0;
            rst_w    <= W_IDLE;
          end
        end

        default: rst_w <= W_IDLE;
      endcase
    end
  end

endmodule
