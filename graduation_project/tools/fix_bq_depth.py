# B 队列加深到 64（B_LAT 最大 2047 时仍可能有 >16 个 B 待发），并加溢出断言
import io

P = 'rtl/tb/axi_slv_ram.sv'
s = io.open(P, encoding='utf-8').read()

# 1) 独立 BQ 深度
s = s.replace('  localparam int AWQ_D = MAXQ;                 // 队列物理深度（逻辑深度由 q_depth 控制）',
              '  localparam int AWQ_D = MAXQ;                 // AW/AR 队列物理深度（逻辑深度由 q_depth 控制）\n'
              '  localparam int BQ_D  = 64;                   // B 队列深度：B_LAT 大时可能有几十个 B 待发，\n'
              '                                               // 原来借用 16 深的队列会溢出丢 B（R1B31 档实测）。')

# 2) B 队列数组与指针改用 BQ_D
s = s.replace('  logic [ID_W-1:0]   bq_id   [0:AWQ_D-1];', '  logic [ID_W-1:0]   bq_id   [0:BQ_D-1];')
s = s.replace('  int unsigned       bq_due  [0:AWQ_D-1];', '  int unsigned       bq_due  [0:BQ_D-1];')
s = s.replace('        bq_wp <= (bq_wp + 1) % AWQ_D;', '        bq_wp <= (bq_wp + 1) % BQ_D;')
s = s.replace('        bq_rp  <= (bq_rp + 1) % AWQ_D;', '        bq_rp  <= (bq_rp + 1) % BQ_D;')
s = s.replace('          bq_wp <= (bq_wp + 1) % AWQ_D;', '          bq_wp <= (bq_wp + 1) % BQ_D;')

# 3) 溢出断言
s = s.replace('          bq_cnt <= bq_cnt + 1;',
              '          bq_cnt <= bq_cnt + 1;\n'
              '          if (bq_cnt >= BQ_D) err("B 队列溢出（BQ_D 不足）");')

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('bq depth -> 64')
