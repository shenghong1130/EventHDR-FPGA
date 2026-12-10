import io

# ================= mux =================
P = 'rtl/rtl/axi_master_mux_multi.sv'
s = io.open(P, encoding='utf-8', errors='ignore').read()
assert 'ifq_epoch' not in s, 'mux already patched'

# ① 端口
a = '  output logic              scan_rd_ack,   // ★ 受理应答（1 拍脉冲）：告诉 ABS"这笔已收下"'
assert a in s
s = s.replace(a, a + '\n'
              '  input  logic [1:0]        rd_epoch,      // ★ 当前阶段序号（EV=0/扫描=1/量化=2/LDR=3）\n'
              '  //   ★ 生产/消费严格配对：请求受理时盖 epoch，投递时比对；不匹配的拍【消费掉但不投递】。\n'
              '  //   这样任何迟到的、被覆盖上下文的、串味的拍都不可能进入别的阶段。', 1)

# ② 条目 epoch 数组
b = 'logic        ifq_lastreq[0:IFQ_D-1];'
assert b in s
s = s.replace(b, b + '\n'
              'logic [1:0]  ifq_epoch [0:IFQ_D-1];    // 该条目所属阶段（受理时采样）\n'
              'wire  [1:0]  ifq_hepoch = ifq_epoch[ifq_rp];', 1)

# ③ 推条目时盖 epoch
c = 'ifq_kind [ifq_wp] <= sc_rd_active ? K_SC : rd_kind_q;'
assert c in s
s = s.replace(c, c + '\n            ifq_epoch[ifq_wp] <= rd_epoch;', 1)

# ④ SCAN / APS 投递加 epoch 比对
d1 = 'assign scan_rd_valid = !ifq_empty && (ifq_hkind == K_SCAN) && m_axi_rvalid;'
assert d1 in s
s = s.replace(d1, 'assign scan_rd_valid = !ifq_empty && (ifq_hkind == K_SCAN) && m_axi_rvalid\n'
                  '                       && (ifq_hepoch == rd_epoch);   // ★ 只交付本阶段的拍', 1)

d2 = 'assign aps_rd_valid  = !ifq_empty && (ifq_hkind == K_APS)  && m_axi_rvalid;'
assert d2 in s
s = s.replace(d2, 'assign aps_rd_valid  = !ifq_empty && (ifq_hkind == K_APS)  && m_axi_rvalid\n'
                  '                       && (ifq_hepoch == rd_epoch);   // ★ 同上', 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('mux: epoch pairing added')

# ================= top =================
P = 'rtl/rtl/efhi_preprocess_top.sv'
s = io.open(P, encoding='utf-8', errors='ignore').read()
assert 'rd_epoch' not in s, 'top already patched'

# 声明 + 组合逻辑（放在 mux 实例之前）
e = ') u_axi_mux ('
assert e in s
s = s.replace(e,
              '// ★ 阶段序号：用于读通路的"生产/消费"配对（EV=0 / 扫描=1 / 量化=2 / LDR=3）\n'
              'logic [1:0] rd_epoch;\n'
              'always_comb begin\n'
              '  if (tstate == T_EVT)                  rd_epoch = 2\'d0;\n'
              '  else if (tstate == T_SCANQUANT)       rd_epoch = (u_absmax_quant.state == 3\'d3) ? 2\'d2 : 2\'d1;\n'
              '  else                                  rd_epoch = 2\'d3;   // T_LDR / T_DRAIN\n'
              'end\n\n' + e, 1)

# 连到 mux
f = '    .scan_rd_ack(scan_rd_ack),'
assert f in s
s = s.replace(f, f + '\n    .rd_epoch(rd_epoch),', 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('top: rd_epoch generated & connected')
