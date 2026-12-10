# 队列数组上电清零：bq_due 未初始化会让 `cyc >= bq_due` 恒为假（X）⇒ B 永不发（B2000 档实测死锁）
import io

P = 'rtl/tb/axi_slv_ram.sv'
s = io.open(P, encoding='utf-8').read()

anchor = '  // ============================================================ 主时序'
init = '''  // 队列数组上电清零（未初始化会读 X：`cyc >= bq_due` 恒假 ⇒ B 永不发放）
  initial begin
    for (int i = 0; i < BQ_D; i++) begin
      bq_due[i] = 0; bq_id[i] = '0;
    end
    for (int i = 0; i < AWQ_D; i++) begin
      awq_addr[i] = '0; awq_size[i] = '0; awq_len[i] = '0; awq_id[i] = '0;
      arq_addr[i] = '0; arq_size[i] = '0; arq_len[i] = '0; arq_id[i] = '0;
    end
  end

'''
if anchor not in s:
    print('MISS anchor')
else:
    s = s.replace(anchor, init + anchor)
    io.open(P, 'w', encoding='utf-8', newline='').write(s)
    print('queues initialized')
