// =============================================================================
// dm_cmd.sv —— AXI DataMover 命令生成（替换手写 AXI 协议引擎的核心模块）
//
// 为什么需要它：
//   DataMover 只吃一条 72 bit 命令 {TAG,SADDR,BTT,EOF}，**BTT 只有 16 位**
//   （实测 C_MM2S_BTT_USED=16）⇒ 单次最多 65535 B。3.2 MB 的事件流必须拆成
//   ≥49 条命令。本模块负责：把「基址 + 总长」拆成命令序列，并做 AXIS 握手。
//
// 位域来源（实测 + 源码双证，见 docs/DataMover重构方案.md §三）：
//   [15:0]  BTT   （字节数）
//   [23]    TYPE
//   [30]    EOF   （决定流末尾是否 TLAST）
//   [63:32] SADDR （字节地址）
//   [67:64] TAG
//
// ★注意：BTT **不需要 32 B 对齐** —— 末尾不足一拍的字节由 TKEEP/WSTRB 标记。
// ★★更正（2026-11-02）：**4 KB 边界必须在这里处理**。
//   原先注释写"DataMover 内部会自动拆 burst"是错的：DataMover 只按
//   c_mm2s_burst_size(=64 拍) 拆，完全不看 4 KB 页，实测会发出
//   跨 0x…D000 的 2 KB burst，PS HP0 / AXI 协议检查器直接判非法。
//   ⇒ 已在 this_btt32 计算里按页边界截断（见 §168 注释）。
// =============================================================================
// （本文件不使用 `default_nettype none：ModelSim 会把 input logic 端口判成 implicit net）

// -----------------------------------------------------------------------------
// 纯组合打包器（可单独例化，零延迟）
// -----------------------------------------------------------------------------
module dm_cmd_pack #(
    parameter int ADDR_W = 32,
    parameter int BTT_W  = 16            // = C_MM2S_BTT_USED
) (
    input  logic [ADDR_W-1:0] addr,
    input  logic [BTT_W-1:0]  btt,
    input  logic [3:0]        tag,
    input  logic              eof,
    output logic [71:0]       cmd
);

    localparam int BTT_LSB  = 0;
    localparam int TYPE_BIT = 23;
    localparam int EOF_BIT  = 30;
    localparam int ADDR_LSB = 32;
    localparam int TAG_LSB  = 64;

    always_comb begin
        cmd = 72'd0;
        cmd[BTT_LSB  +: BTT_W]  = btt;
        cmd[TYPE_BIT]           = 1'b0;
        cmd[EOF_BIT]            = eof;
        cmd[ADDR_LSB +: ADDR_W] = addr;
        cmd[TAG_LSB  +: 4]      = tag;
    end

endmodule

// -----------------------------------------------------------------------------
// 命令时序器：把一次「基址 + 总长」的传输拆成 ≤MAX_BTT 的若干条命令，逐条送 AXIS
//
//   start 1 拍脉冲 → busy 拉高 → 逐条发 cmd（tvalid/tready 握手）
//   最后一条带 eof=1（对应流的 TLAST）→ 全部受理后 done 1 拍脉冲
//
//   ★地址每次前进实际发出的字节数；剩余字节数同步递减。
//   ★MAX_BTT 取 65535（16 位满载），不做 32 B 对齐（由 TKEEP 处理尾部）。
// -----------------------------------------------------------------------------
module dm_cmd_seq #(
    parameter int ADDR_W  = 32,
    parameter int MAX_BTT = 65535,       // BTT 16 位上限
    parameter int TAG_W   = 4
) (
    input  logic              clk,
    input  logic              reset_n,
    // 请求
    input  logic              start,     // 1 拍脉冲
    input  logic [ADDR_W-1:0] base,      // 起始字节地址
    input  logic [31:0]       bytes,     // 本次传输总字节数（>0）
    input  logic [TAG_W-1:0]  tag,
    output logic              busy,
    output logic              done,      // 1 拍脉冲
    // 命令 AXIS（接 DataMover 的 s_axis_*_cmd）
    output logic [71:0]       cmd_tdata,
    output logic              cmd_tvalid,
    input  logic              cmd_tready,
    // 自证计数（上板/仿真对账用）
    output logic [31:0]       cmd_issued,
    output logic [31:0]       bytes_issued
);

    localparam int BTT_W = 16;
    // ★BTT 必须是 32 B 的倍数（AXI 读地址 32 B 对齐；且末拍不足一整拍会让
    //   下一笔的起始地址错位 1 字节 ⇒ 实测这会让 beat#2048 起全错）。
    //   16 位 BTT 的对齐上限 = 65535 & ~31 = 65472（2046 拍）
    localparam int MAX_BTT_ALIGNED = (MAX_BTT / 32) * 32;

    logic [ADDR_W-1:0] cur_addr;
    logic [31:0]       remaining;
    logic              in_frame;         // 正在发命令序列
    logic [31:0]       n_cmd;
    logic [31:0]       n_byte;

    // ---- 本条的字节数 = min(remaining, MAX_BTT_ALIGNED, 到 4 KB 边界的字节数) ----
    logic [31:0]       this_btt32;
    logic [BTT_W-1:0]  this_btt;
    logic              this_eof;

    always_comb begin
        logic [31:0] cap;
        logic [31:0] to_bnd;

        if (remaining > 32'(MAX_BTT_ALIGNED))
            cap = 32'(MAX_BTT_ALIGNED);
        else
            cap = ((remaining + 32'd31) / 32'd32) * 32'd32;          // 向上对齐
        if (cap == 32'd0) cap = 32'd32;                              // 防 0

        // ★★§168（2026-11-02）：**不得跨 4 KB 边界**（AXI4 A3.4.1）。
        //   教训：原注释"4 KB 边界由 DataMover 内部自动拆 burst"是错的 ——
        //   DataMover 只按 c_mm2s_burst_size(=64 拍) 拆，不看 4 KB 页。
        //   实测整板 TB：APS 读 0x0203_CF00 + 64 拍×32 B = 2048 B 恰好跨过 0x0203_D000，
        //   PS VIP 的协议检查器报
        //     Fatal: AXI4_ERRM_ARADDR_BOUNDARY (ARLEN=0x7f, ARSIZE=4)
        //   上板同样非法（HP0 会 SLVERR/挂死）。
        //
        //   ★★§168 定案：**按页切碎是错的方向**。DataMover 每个 burst 固定 2048 B，
        //     只要命令起点是 2 KB 对齐，burst 起点就永远落在 0x…000 / 0x…800，
        //     不会跨页；而 TB / app 给的 EVT/APS 基址本来就是 4 KB 对齐。
        //     之前按 4 KB 切碎后实测出现**同一地址被重复发起**（ddrc 连续两次
        //     0x0100_6000），事件流时间戳回退 ⇒ ERROR_CODE=4。
        //   ⇒ 这里恢复"单条命令跑完"，改为**约束**：EVT_ADDR / APS_ADDR 必须
        //     2 KB 对齐（TB 与 app 都满足；不满足时由 PS 侧保证）。
        //   注：若将来必须支持任意对齐，正确做法是把 CAP 向下取整到 2048 B 的
        //     整数倍（不足一条 burst 时整条按剩余长度发），而不是简单按页截断。

        // ★★§168 定案（2026-11-02）：**一条命令只发一个 burst（2048 B）**，
        //   地址推进交给本模块的 cur_addr（已实测正确）。
        //   二分实验（msim/board_rl128.log / board_rl256.log）：
        //     · BTT=2048（1 burst）→ AR#0=0x0100_0000，64 拍 + RLAST ✓
        //     · BTT=4096（2 burst）→ AR#0=0x0100_0000、AR#1 **也是 0x0100_0000**
        //       ⇒ 第 2 个 burst 地址不推进 ⇒ 读端拿到"前 2 KB 重放"
        //       ⇒ 时间戳回退 ⇒ ERROR_CODE=4（ERR_ORDER）
        //   DataMover 模型自身不推进 burst 地址（与 ARBURST、4 KB 页边界都无关）。
        //   代价：命令数 = 字节数/2048（32 KB → 16 条），命令通道带宽绰绰有余。
        if (cap > 32'd2048) cap = 32'd2048;
        // ★★关键修复（2026-11-06）：命令**不得跨越 2 KB 边界**。
        //   原实现固定 BTT=2048 且假设起点 2 KB 对齐；但 LDR 读 APS 的地址是
        //     aps_base + 3*(y0+row)*stride ，stride=11520 时
        //     3*11520*k mod 2048 = 1792k mod 2048 ⇒ 仅 k%8==0 才对齐。
        //   不对齐时首条 2048 B burst 跨页 ⇒ 数据错位（板上实测 70.5% 错、
        //   正确行严格为 (y0+r)%8==0，stride=12288 时 100% 正确）。
        if (cap > (32'd2048 - {21'd0, cur_addr[10:0]}))
            cap = 32'd2048 - {21'd0, cur_addr[10:0]};

        this_btt32 = cap;
        this_btt   = cap[BTT_W-1:0];
        // 只有"本条之后没有剩余"才是流末尾 ⇒ 置 EOF（产生 TLAST）
        this_eof   = (remaining <= cap);
    end

    // ---- 打包 ----
    dm_cmd_pack #(.ADDR_W(ADDR_W), .BTT_W(BTT_W)) u_pack (
        .addr(cur_addr), .btt(this_btt), .tag(tag), .eof(this_eof),
        .cmd(cmd_tdata)
    );

    // ---- 只在需要时拉 tvalid ----
    assign cmd_tvalid = in_frame && (remaining != 32'd0);

    wire cmd_fire = cmd_tvalid && cmd_tready;

    assign busy         = in_frame;
    assign cmd_issued   = n_cmd;
    assign bytes_issued = n_byte;

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            cur_addr  <= '0;
            remaining <= 32'd0;
            in_frame  <= 1'b0;
            done      <= 1'b0;
            n_cmd     <= 32'd0;
            n_byte    <= 32'd0;
        end else begin
            done <= 1'b0;

            if (start) begin
                cur_addr  <= base;
                remaining <= bytes;
                in_frame  <= (bytes != 32'd0);
                n_cmd     <= 32'd0;
                n_byte    <= 32'd0;
            end else if (cmd_fire) begin
                // ★★§168 修正：结束条件是 "本条之后 remaining==0"，
                //   不能再写 `remaining <= MAX_BTT_ALIGNED` —— 加了 4 KB 页截断后
                //   每条的字节数可能远小于 MAX_BTT_ALIGNED（首条最多 4 KB），
                //   用旧判据会在**第一条之后就收尾**（实测只读了 128 拍/4 KB 就停，
                //   事件流没有 TLAST，读端一直等 ⇒ ERROR_CODE=4）。
                logic [31:0] rem_n;
                rem_n     = (remaining > this_btt32) ? (remaining - this_btt32) : 32'd0;
                cur_addr  <= cur_addr  + ADDR_W'(this_btt32);
                remaining <= rem_n;                 // 饱和减法（末条向上对齐可能超出）
                n_cmd     <= n_cmd  + 32'd1;
                n_byte    <= n_byte + this_btt32;
                if (rem_n == 32'd0) begin
                    in_frame <= 1'b0;               // 本条是最后一条
                    done     <= 1'b1;
                end
            end
        end
    end

endmodule


