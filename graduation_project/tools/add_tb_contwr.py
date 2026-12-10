# 给 mux 自测 TB 加：① axi_err_sub 连接 ② 连续写用例（req 从不撤销，复现量化器行为）
import io

P = 'rtl/tb/tb_axi_mux_selfcheck.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

# ① 端口
if 'axi_err_sub' not in s:
    s = s.replace("  logic [3:0]        axi_err_code;",
                  "  logic [3:0]        axi_err_code;\n  logic [31:0]       axi_err_sub;", 1)
    s = s.replace(".outstanding_cnt(outstanding_cnt), .axi_err_code(axi_err_code)",
                  ".outstanding_cnt(outstanding_cnt), .axi_err_code(axi_err_code), .axi_err_sub(axi_err_sub)", 1)

# ② 连续写任务
if 'out_write_cont' not in s:
    anchor = "  // ---------------- 主流程 ----------------"
    assert anchor in s
    task = """  // 连续写：out_wr_req 始终为高（量化器的真实行为），只换 addr/data
  task automatic out_write_cont(input [63:0] a, input int n, input int bl);
    int k, t;
    b_lat = bl; k = 0;
    out_wr_addr = a; out_wr_data = 64'hC0DE_0000_0000_0000; out_wr_strb = {STB_W{1'b1}};
    out_wr_req = 1'b1;
    t = 0;
    while ((k < n) && (t < 20000)) begin
      @(posedge clk); t++;
      if (out_wr_gnt) begin
        k++;
        out_wr_addr = a + 64'(k) * 32;
        out_wr_data = 64'hC0DE_0000_0000_0000 + k;
      end
    end
    out_wr_req = 1'b0;
    t = 0;
    while ((done_n < gnt_n) && (t < 40000)) begin @(posedge clk); t++; end
  endtask

"""
    s = s.replace(anchor, task + anchor, 1)

# ③ 用例（放在 T6 之后）
if 'out_write_cont(64' not in s:
    a2 = "    // T7 OUT 写 32 笔（B 延迟 32，压 wr_fifo/owner）"
    assert a2 in s
    s = s.replace(a2,
"""    // T6b 连续写 32 笔（req 从不撤销 —— 复现量化器行为，查孤儿 B）
    begin
      int g0, d0, e0;
      g0 = gnt_n; d0 = done_n; e0 = axi_err_code;
      wait_idle();
      out_write_cont(64'hC000, 32, 1);
      chk((gnt_n - g0) == 32, $sformatf("连续写 32 笔：gnt=%0d", gnt_n - g0));
      chk((done_n - d0) == 32, $sformatf("连续写 32 笔：done=%0d", done_n - d0));
      chk(axi_err_code == e0, $sformatf("连续写：无 AXI 错误（err=%0d sub=0x%08x）", axi_err_code, axi_err_sub));
    end

""" + a2, 1)

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('tb cont-wr case added' if s != orig else 'no change')
