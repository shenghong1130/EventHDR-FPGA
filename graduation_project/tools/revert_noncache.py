# 回退 non-cacheable 补丁（前人实测：非缓存写仅 15 MB/s，清 scratch 要 21 分钟 ⇒ 不可取）
import io, re

TARGETS = ['fpga/vitis/efhi_test/src/main.c', 'fpga/vitis/ws/net_test/src/main.c',
           'fpga/vitis/ws/efhi_test/src/main.c']

for P in TARGETS:
    try:
        s = io.open(P, encoding='utf-8').read()
    except FileNotFoundError:
        print('skip(no file):', P)
        continue
    if 'efhi_set_noncache' not in s:
        print('clean:', P)
        continue
    # 1) 删调用行（可能多行）
    s = re.sub(r'[ \t]*efhi_set_noncache\(\);[^\n]*\n', '', s)
    # 2) 删 include
    s = s.replace('#include "xil_mmu.h"\n', '')
    # 3) 删 helper（从注释块或 static void 起，到函数结束的 "}\n"）
    i = s.find('static void efhi_set_noncache(void)')
    if i > 0:
        # 向上吃掉紧邻的注释块
        j = s.rfind('/*', 0, i)
        start = j if (j > 0 and i - j < 400) else i
        k = s.find('\n}\n', i)
        if k > 0:
            s = s[:start] + s[k + 3:]
    io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
    print('reverted:', P, '| residual refs =', s.count('efhi_set_noncache'))
