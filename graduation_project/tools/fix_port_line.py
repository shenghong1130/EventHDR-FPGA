# 修端口行：原注释末尾多了一个逗号（被吞进注释里）⇒ 端口列表缺分隔符
import io

P = 'rtl/rtl/axi_master_mux_multi.sv'
lines = io.open(P, encoding='utf-8').read().split('\n')
for i, ln in enumerate(lines):
    if 'axi_err_sub' in ln and 'output' in ln:
        lines[i] = "  output logic [31:0] axi_err_sub,    // [7:0] 孤儿B  [15:8] BRESP错  [23:16] RRESP错"
        print('fixed line', i + 1)
io.open(P, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines))
