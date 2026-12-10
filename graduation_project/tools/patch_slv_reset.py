# 1) 模型：ready/valid 在复位期门控为 0（AXI 不强制，但模型这样做更稳、也便于自测）
# 2) 自测 BFM：strb 只置 1<<size 个字节通道（原来置 8 个，属非法激励）
import io

P = 'rtl/tb/axi_slv_ram.sv'
s = io.open(P, encoding='utf-8').read()
pairs = [
 ("assign s_awready = pipe_en ? ((awq_cnt < q_depth) && !aw_gap_r)\n                             : ((awq_cnt == 0) && !s_bvalid && !aw_gap_r);",
  "assign s_awready = reset_n && (pipe_en ? ((awq_cnt < q_depth) && !aw_gap_r)\n                                                  : ((awq_cnt == 0) && !s_bvalid && !aw_gap_r));"),
 ("assign s_wready  = (wpend_cnt > 0) && !w_gap_r;",
  "assign s_wready  = reset_n && (wpend_cnt > 0) && !w_gap_r;"),
 ("assign s_arready = pipe_en ? ((arq_cnt < q_depth) && !ar_gap_r)\n                             : ((arq_cnt == 0) && !r_active && (r_wait == 0) && !ar_gap_r);",
  "assign s_arready = reset_n && (pipe_en ? ((arq_cnt < q_depth) && !ar_gap_r)\n                                                  : ((arq_cnt == 0) && !r_active && (r_wait == 0) && !ar_gap_r));"),
 ("assign s_bvalid  = (bq_cnt > 0) && (cyc >= bq_due[bq_rp]) && !b_gap_r;",
  "assign s_bvalid  = reset_n && (bq_cnt > 0) && (cyc >= bq_due[bq_rp]) && !b_gap_r;"),
 ("assign s_rvalid  = r_active && !r_gap_r;",
  "assign s_rvalid  = reset_n && r_active && !r_gap_r;"),
]
for o, n in pairs:
    if o not in s:
        print('MISS model:', o.split('\n')[0][:60])
    s = s.replace(o, n)
io.open(P, 'w', encoding='utf-8', newline='').write(s)

T = 'rtl/tb/tb_axi_slv_selfcheck.sv'
t = io.open(T, encoding='utf-8').read()
o2 = "      for (int k = 0; k < 8; k++) begin                       // 8 字节图样（够 4B/32B 用）"
n2 = "      for (int k = 0; k < (1 << size); k++) begin              // 只置 1<<size 个字节通道"
if o2 not in t:
    print('MISS bfm')
t = t.replace(o2, n2)
io.open(T, 'w', encoding='utf-8', newline='').write(t)
print('patched')
