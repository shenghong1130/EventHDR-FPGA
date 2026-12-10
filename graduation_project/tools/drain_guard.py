import io

P = 'rtl/rtl/absmax_quant.sv'
s = io.open(P, encoding='utf-8').read()

old = '          if (scan_max > m_reg) m_reg <= scan_max;'
assert old in s, 'anchor miss'

# 排水期间（scan_last_seen=1）到达的多余拍是"上一遍自身的重复 AR 读"，读到的是
# scratch 之外的数据（可能是脏值或别的缓冲区）⇒ 不能参与 absmax，否则量化比例被抬高。
new = ('          // ★ 2026-10-22：排水期间到达的多余拍不参与 absmax（它们读的是 scratch 之外，\n'
       '          //   可能是脏值/别的缓冲区，会把量化比例抬坏）\n'
       '          if (!scan_last_seen && (scan_max > m_reg)) m_reg <= scan_max;')

s = s.replace(old, new, 1)
io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('absmax: drain-phase beats excluded from absmax')
