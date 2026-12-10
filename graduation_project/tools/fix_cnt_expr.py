# 把各队列计数改成"单表达式"更新（同一 always 块里两次非阻塞赋值会后者胜 ⇒ 同拍 push+pop 时计数漂移）
import io

P = 'rtl/tb/axi_slv_ram.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

# 1) 去掉分散的 ±1 赋值
drops = [
    '        awq_cnt <= awq_cnt + 1;\n',
    '          awq_cnt   <= awq_cnt - 1;\n',
    '        wpend_cnt <= wpend_cnt + 1;\n',
    '          wpend_cnt <= wpend_cnt - 1;\n',
    '          bq_cnt <= bq_cnt + 1;\n',
    '          if (bq_cnt >= BQ_D) err("B 队列溢出（BQ_D 不足）");\n',
    '        bq_cnt <= bq_cnt - 1;\n',
    '        arq_cnt <= arq_cnt + 1;\n',
    '        arq_cnt  <= arq_cnt - 1;\n',
]
for d in drops:
    if d in s:
        s = s.replace(d, '')
    else:
        print('MISS drop:', d.strip()[:50])

# 2) 在 always 块末尾（间隙倒计时之后、end 之前）加统一计数更新
anchor = "      if (b_gap_r)  begin if ((b_gap_c + 1) >= b_gap_n)  begin b_gap_r  <= 0; b_gap_c  <= 0; end else b_gap_c  <= b_gap_c + 1; end"
add = anchor + '''

      // ---- 队列计数：单表达式更新（同拍 push+pop 必须净额正确）----
      awq_cnt   <= awq_cnt   + ((aw_hs)             ? 1 : 0)
                            - ((w_hs && s_wlast)    ? 1 : 0);
      wpend_cnt <= wpend_cnt + ((aw_hs)             ? 1 : 0)
                            - ((w_hs && s_wlast)    ? 1 : 0);
      bq_cnt    <= bq_cnt    + ((w_hs && s_wlast)   ? 1 : 0)
                            - ((s_bvalid && s_bready) ? 1 : 0);
      arq_cnt   <= arq_cnt   + ((ar_hs)             ? 1 : 0)
                            - ((r_load)             ? 1 : 0);'''

if anchor not in s:
    print('MISS anchor')
else:
    s = s.replace(anchor, add)

# 3) r_load 线（读装载条件）定义为 wire，供上面使用
s = s.replace('  wire ar_hs = s_arvalid && s_arready;',
              '  wire ar_hs = s_arvalid && s_arready;\n'
              '  wire r_load = !r_active && (arq_cnt > 0) && (r_wait == 0);   // 读通道装载一拍')

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('cnt expressions unified' if s != orig else 'no change')
