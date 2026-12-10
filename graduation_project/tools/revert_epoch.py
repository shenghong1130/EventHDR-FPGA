import io

# ---------- mux：删除 epoch 相关 ----------
P = 'rtl/rtl/axi_master_mux_multi.sv'
s = io.open(P, encoding='utf-8', errors='ignore').read()

reps = [
    # 端口 + 注释块
    ("""
  input  logic [1:0]        rd_epoch,      // ★ 当前阶段序号（EV=0/扫描=1/量化=2/LDR=3）
  //   ★ 生产/消费严格配对：请求受理时盖 epoch，投递时比对；不匹配的拍【消费掉但不投递】。
  //   这样任何迟到的、被覆盖上下文的、串味的拍都不可能进入别的阶段。""", ""),
    # 条目数组
    ("""
logic [1:0]  ifq_epoch [0:IFQ_D-1];    // 该条目所属阶段（受理时采样）""", ""),
    ("""
wire  [1:0]  ifq_hepoch = ifq_epoch[ifq_rp];   // 队首条目的阶段号""", ""),
    # 推条目
    ("""
            ifq_epoch[ifq_wp] <= rd_epoch;""", ""),
    # 投递门控 → 还原
    ("""assign scan_rd_valid = !ifq_empty && (ifq_hkind == K_SCAN) && m_axi_rvalid
                       && (ifq_hepoch == rd_epoch);   // ★ 只交付本阶段的拍""",
     """assign scan_rd_valid = !ifq_empty && (ifq_hkind == K_SCAN) && m_axi_rvalid;"""),
    ("""assign aps_rd_valid  = !ifq_empty && (ifq_hkind == K_APS)  && m_axi_rvalid
                       && (ifq_hepoch == rd_epoch);   // ★ 同上""",
     """assign aps_rd_valid  = !ifq_empty && (ifq_hkind == K_APS)  && m_axi_rvalid;"""),
]
for a, b in reps:
    if a in s:
        s = s.replace(a, b, 1)
    else:
        print('!! mux anchor miss:', a.strip().split('\n')[0][:60])
io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('mux: epoch removed ->', 'ifq_epoch' in s or 'rd_epoch' in s)

# ---------- top：删除 rd_epoch 生成与连线 ----------
P = 'rtl/rtl/efhi_preprocess_top.sv'
L = io.open(P, encoding='utf-8', errors='ignore').read().split('\n')
out, n = [], 0
for l in L:
    if ('rd_epoch' in l) or ('阶段序号：用于读通路' in l) or ('生产/消费"配对' in l):
        n += 1
        continue
    out.append(l)
# always_comb 的三行分支（不含 rd_epoch 字样？含。已随上一步删除）
s = '\n'.join(out)
s = s.replace("always_comb begin\n  end\n", "")
io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('top: removed %d lines; residual rd_epoch=%s' % (n, 'rd_epoch' in s))
