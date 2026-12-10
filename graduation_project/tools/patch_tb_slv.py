# 把 tb_efhi_preprocess.sv 里 174..466 行的手写 DDR 模型替换为合规从机例化 + 存储器口。
# 保留：mem 声明（TB 层）、305..371 的独立 AXI 协议检查块（由调用方按行号保留）。
import io, sys, re

P = 'rtl/tb/tb_efhi_preprocess.sv'
src = io.open(P, encoding='utf-8', errors='strict').read()
lines = src.split('\n')          # lines[i] 对应第 i+1 行

NEW = r'''  // ================================================================ AXI4 从设备（合规模型）
  //   协议引擎：rtl/tb/axi_slv_ram.sv（AW/W/B/AR/R 五通道独立、ready 不依赖自身 valid、
  //   B 只在整笔 WLAST 后产生、RLAST 严格落位、可注入反压/延迟/错误响应）。
  //   存储器仍在 TB 的 mem 阵列（组合读写口）⇒ golden 装载/比对零改动。
  logic        ddr_wr_en;
  logic [63:0] ddr_wr_addr;
  logic [255:0] ddr_wr_data;
  logic [31:0] ddr_wr_strb;
  logic [63:0] ddr_rd_addr;
  logic [255:0] ddr_rd_data;

  axi_slv_ram #(.DATA_W(256), .ADDR_W(64), .ID_W(4), .STB_W(32), .MAXQ(16)) u_ddr (
    .clk(clk), .reset_n(reset_n),
    .s_awid(m_awid), .s_awaddr(m_awaddr), .s_awlen(m_awlen), .s_awsize(m_awsize),
    .s_awburst(m_awburst), .s_awvalid(m_awvalid), .s_awready(m_awready),
    .s_wdata(m_wdata), .s_wstrb(m_wstrb), .s_wlast(m_wlast),
    .s_wvalid(m_wvalid), .s_wready(m_wready),
    .s_bid(m_bid), .s_bresp(m_bresp), .s_bvalid(m_bvalid), .s_bready(m_bready),
    .s_arid(m_arid), .s_araddr(m_araddr), .s_arlen(m_arlen), .s_arsize(m_arsize),
    .s_arburst(m_arburst), .s_arvalid(m_arvalid), .s_arready(m_arready),
    .s_rid(m_rid), .s_rdata(m_rdata), .s_rresp(m_rresp), .s_rlast(m_rlast),
    .s_rvalid(m_rvalid), .s_rready(m_rready),
    .mem_wr_en(ddr_wr_en), .mem_wr_addr(ddr_wr_addr),
    .mem_wr_data(ddr_wr_data), .mem_wr_strb(ddr_wr_strb),
    .mem_rd_addr(ddr_rd_addr), .mem_rd_data(ddr_rd_data)
  );

  // 存储器写：与非阻塞赋值同沿（与旧模型的写入时刻一致）
  //   用 always（非 always_ff）：mem 还要在上电时被 initial 清零，always_ff 不允许混驱。
  int dw_n = 0;
  always @(posedge clk) begin
    if (ddr_wr_en) begin
      // 定向探针：只看 scratch A 的 0x050000A0..0x050000C8（首个失配区附近）
      if (ddr_wr_addr[25:0] >= 26'h0500_00A0 && ddr_wr_addr[25:0] <= 26'h0500_00C8 && dw_n < 40) begin
        dw_n <= dw_n + 1;
        $display("[dw] #%0d addr=%h strb=%h d0=%h d8=%h",
                 dw_n, ddr_wr_addr[25:0], ddr_wr_strb, ddr_wr_data[63:0], ddr_wr_data[127:64]);
      end
    end
    if (ddr_wr_en)
      for (int i = 0; i < 32; i++)
        if (ddr_wr_strb[i]) mem[ddr_wr_addr[25:0] + i] <= ddr_wr_data[i*8 +: 8];
  end

  // 存储器读：组合（旧模型 m_rdata 也是当拍由 mem 组合拼出，保持逐拍一致）
  always_comb begin
    for (int i = 0; i < 32; i++) ddr_rd_data[i*8 +: 8] = mem[ddr_rd_addr[25:0] + i];
  end
'''

# 保留 305..371 的独立协议检查块（原行号），其余 174..466 删除
KEEP_S = 305 - 1        # 0-based
KEEP_E = 371            # 0-based exclusive -> 保留 lines[KEEP_S:KEEP_E]

head = lines[:173]                     # 1..173
keep = lines[KEEP_S:KEEP_E]            # 305..371
tail = lines[466:]                     # 467..

out = '\n'.join(head) + '\n' + NEW + '\n' + '\n'.join(keep) + '\n' + '\n'.join(tail)
io.open(P, 'w', encoding='utf-8', newline='').write(out)
print('patched: head=%d keep=%d tail=%d' % (len(head), len(keep), len(tail)))
