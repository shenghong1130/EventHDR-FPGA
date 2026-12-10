# 修正 mux 自测 TB：
#   ① 客户端协议：收到第一拍 rd_valid 就撤 req（与 evt_reader / absmax_quant 的 req_hold 一致）
#   ② 去掉 EV 4 拍用例（设计约束：EV 段长 1 beat）
import io

P = 'rtl/tb/tb_axi_mux_selfcheck.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

# ① ev
s = s.replace("""        if (ev_rd_data !== exp) ok = 0;
        k++;""",
"""        if (ev_rd_data !== exp) ok = 0;
        k++;
        if (k == 1) ev_rd_req = 0;      // 收到第一拍即撤 req（req_hold 语义）""")

# ① scan
s = s.replace("""        if (scan_rd_data !== exp) ok = 0;
        k++;""",
"""        if (scan_rd_data !== exp) ok = 0;
        k++;
        if (k == 1) scan_rd_req = 0;""")

# ① aps
s = s.replace("""        if (aps_rd_data !== exp) ok = 0;
        k++;""",
"""        if (aps_rd_data !== exp) ok = 0;
        k++;
        if (k == 1) aps_rd_req = 0;""")

# ② 删除 EV 4 拍用例
s = s.replace("    rd_check_ev(64'h100, 1);\n    rd_check_ev(64'h140, 4);",
              "    rd_check_ev(64'h100, 1);\n    rd_check_ev(64'h140, 1);   // EV 段长固定 1 beat（设计约束）")

# 超时放宽到 20 ms（APS 120 拍 + 随机 ready）
s = s.replace("#5_000_000;", "#20_000_000;")
s = s.replace("[mx] TIMEOUT (5 ms)", "[mx] TIMEOUT (20 ms)")

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('muxtb fixed' if s != orig else 'no change')
