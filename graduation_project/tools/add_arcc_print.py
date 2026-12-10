import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()
if 'ARCC:' in s:
    print('already present')
    raise SystemExit

# 找到 ARC8 的 $display 起始行，在它前面插入 ARCC 打印
anchor = '        $display("[tb] ARC8:'
i = s.find(anchor)
assert i > 0, 'ARC8 anchor'
ins = ('        $display("[tb] ARCC: end_over=%0d beats=%0d (start-in-range, end past scratch)",\n'
       '                 tb_end_over, tb_end_over_bt);\n')
s = s[:i] + ins + s[i:]
io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('ARCC print inserted')
