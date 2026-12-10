// =============================================================================
// axi_datamover_model.sv —— AXI DataMover 的**行为模型**（仅仿真用）
//
// 为什么需要它：
//   1. ModelSim 无法编译 Xilinx 加密的 DataMover VHDL（依赖 unisim/xpm 等已编译库）
//   2. 真 IP 只在 Vivado 综合时使用 ⇒ 用 `ifdef NATIVE_SIM 切换：
//
//        `ifdef NATIVE_SIM
//          axi_datamover_model u_dm_ev (...);
//        `else
//          axi_datamover       u_dm_ev (...);
//        `endif
//
//   3. 本模型同时是【命令字位域的第二重校验】：位域常量与 dm_cmd.sv 共享同一组
//      localparam，若两边不一致会立刻表现为传输量错误（而不是静默通过）
//
// ★端口与真 IP 的**扁平化**接口保持一致（见 fpga/dm_probe/ip/dm256/dm256.veo），
//   只实现本项目用到的子集：MM2S（读）。S2MM（写）留待 OUT 路径改造时补。
//
// ★行为（已实测对齐）：
//   - BTT 是 16 位字节数
//   - 单个 AR 最大 64 拍（C_MM2S_BURST_SIZE=64）⇒ ARLEN <= 63
//   - ARSIZE = 5（32 B/拍），ARBURST = 01（INCR）
//   - EOF=1 时流的最后一拍置 TLAST
// =============================================================================
`timescale 1ns/1ps

module axi_datamover_model #(
    parameter int DATA_W = 256,     // 32 B/拍
    parameter int ADDR_W = 32,
    parameter int BTT_W  = 16,      // = C_MM2S_BTT_USED
    parameter int MAX_BURST = 64,   // = C_MM2S_BURST_SIZE
    parameter int TAG_W  = 4
) (
    input  logic              clk,
    input  logic              rstn,
    // ---- 命令输入 ----
    input  logic [71:0]       cmd_tdata,
    input  logic              cmd_tvalid,
    output logic              cmd_tready,
    // ---- MM2S 数据流输出 ----
    output logic [DATA_W-1:0] m_tdata,
    output logic [DATA_W/8-1:0] m_tkeep,
    output logic              m_tlast,
    output logic              m_tvalid,
    input  logic              m_tready,
    // ---- 状态 ----
    output logic [7:0]        sts_tdata,
    output logic              sts_tvalid,
    input  logic              sts_tready,
    // ---- AXI4 读主口 ----
    output logic [ADDR_W-1:0] araddr,
    output logic [7:0]        arlen,
    output logic [2:0]        arsize,
    output logic [1:0]        arburst,
    output logic              arvalid,
    input  logic              arready,
    input  logic [DATA_W-1:0] rdata,
    input  logic [1:0]        rresp,
    input  logic              rlast,
    input  logic              rvalid,
    output logic              rready
);

    localparam int BEAT_BYTES = DATA_W / 8;               // 32
    localparam int KEEP_W     = DATA_W / 8;

    // ---- 命令字位域（与 dm_cmd.sv 必须一致）----
    localparam int BTT_LSB  = 0;
    localparam int EOF_BIT  = 30;
    localparam int ADDR_LSB = 32;
    localparam int TAG_LSB  = 64;

    // ---- 命令解析 ----
    logic [ADDR_W-1:0] cur_addr;
    logic [31:0]       rem_bytes;
    logic              frame_eof;
    logic [TAG_W-1:0]  frame_tag;

    // ---- 本笔 burst ----
    logic [8:0]        burst_beats;      // 本 burst 拍数（<=64）
    logic [8:0]        beats_left;       // 本 burst 剩余拍数
    logic              last_burst;       // 本 burst 是否是最后一笔

    typedef enum logic [1:0] { S_IDLE, S_ISSUE, S_FETCH } state_t;
    state_t state;

    wire [31:0] btt_field  = {16'd0, cmd_tdata[BTT_W-1:0]};
    wire        eof_field  = cmd_tdata[EOF_BIT];
    wire [31:0] addr_field = cmd_tdata[ADDR_LSB +: ADDR_W];

    assign cmd_tready = (state == S_IDLE);

    // ---- 计算本 burst 的拍数 ----
    logic [31:0] beats_rem_total;
    logic [8:0]  beats_this;
    always_comb begin
        beats_rem_total = (rem_bytes + BEAT_BYTES - 1) / BEAT_BYTES;   // ceil
        // ★4KB 边界：真 DataMover 保证单个 AR 不跨 4KB（AXI 规则），
        //   在边界处提前截断 burst（ARLEN 变短），下一笔从边界继续。
        //   缺这段 ⇒ 4K 档会发出 addr=0xffe0/len=63 这种跨 4KB 的 AR，
        //   仿真从机接受（所以功能对），但上板 HP0 会 SLVERR/不回响应。
        begin
            logic [31:0] lim;
            logic [31:0] to_bnd;
            lim = (beats_rem_total > 32'(MAX_BURST)) ? 32'(MAX_BURST) : beats_rem_total;
            to_bnd = (32'h1000 - {20'd0, cur_addr[11:0]}) >> 5;   // 到 4KB 边界的拍数
            if (to_bnd == 32'd0) to_bnd = 32'd1;
            if (to_bnd < lim) lim = to_bnd;
            beats_this = 9'(lim);
            last_burst = (beats_rem_total <= lim);
        end
    end

    // ---- AR ----
    assign araddr  = cur_addr;
    assign arlen   = 8'(beats_this - 9'd1);
    assign arsize  = 3'b101;      // 32 B
    assign arburst = 2'b01;       // INCR
    assign arvalid = (state == S_ISSUE) && (rem_bytes != 32'd0);

    // ---- R / stream ----
    assign rready  = (state == S_FETCH) && m_tready;
    assign m_tvalid = (state == S_FETCH) && rvalid;
    assign m_tdata  = rdata;

    // TLAST：本 burst 是最后一笔 且 本拍是最后一拍 且 EOF=1
    wire this_is_last_beat = (beats_left == 9'd1);
    assign m_tlast = (state == S_FETCH) && rvalid && this_is_last_beat &&
                     last_burst && frame_eof;

    // TKeep：最后一拍若字节数不是 32 的整数倍，标记有效字节
    logic [31:0] bytes_in_last_beat;
    always_comb begin
        if (this_is_last_beat && last_burst)
            bytes_in_last_beat = rem_bytes;      // 剩下多少就是多少
        else
            bytes_in_last_beat = 32'd32;
        for (int i = 0; i < KEEP_W; i++)
            m_tkeep[i] = (i < bytes_in_last_beat);
    end

    // ---- 状态机 ----
    always_ff @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            state      <= S_IDLE;
            cur_addr   <= '0;
            rem_bytes  <= 32'd0;
            frame_eof  <= 1'b0;
            frame_tag  <= '0;
            burst_beats<= 9'd0;
            beats_left <= 9'd0;
            sts_tdata  <= 8'd0;
            sts_tvalid <= 1'b0;
        end else begin
            case (state)
                S_IDLE: begin
                    if (cmd_tvalid && cmd_tready) begin
                        cur_addr    <= addr_field;
                        rem_bytes   <= btt_field;
                        frame_eof   <= eof_field;
                        frame_tag   <= cmd_tdata[TAG_LSB +: TAG_W];
                        state       <= (btt_field == 32'd0) ? S_IDLE : S_ISSUE;
                    end
                end

                S_ISSUE: begin
                    if (arvalid && arready) begin
                        burst_beats <= beats_this;
                        beats_left  <= beats_this;
                        state       <= S_FETCH;
                    end
                end

                S_FETCH: begin
                    if (rvalid && m_tready) begin
                        // 本拍已送出
                        cur_addr  <= cur_addr + BEAT_BYTES;
                        rem_bytes <= (rem_bytes > 32'd32) ? (rem_bytes - 32'd32) : 32'd0;
                        if (beats_left == 9'd1) begin
                            // 本 burst 结束
                            beats_left <= 9'd0;
                            if (rem_bytes <= 32'd32) begin
                                // 整个 frame 结束
                                state      <= S_IDLE;
                                sts_tdata  <= {frame_tag, 1'b1, 3'b000};  // {tag, eof, err=0}
                                sts_tvalid <= 1'b1;
                            end else begin
                                state <= S_ISSUE;
                            end
                        end else begin
                            beats_left <= beats_left - 9'd1;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase

            if (sts_tvalid && sts_tready) sts_tvalid <= 1'b0;
        end
    end

endmodule
