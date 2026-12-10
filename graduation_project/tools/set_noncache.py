# 把 PL 共享缓冲区（0x0100_0000 ~ 0x0A00_0000）设为 non-cacheable：
#   CPU 与 PL(HP0) 直接看同一份 DDR，彻底消除 flush/invalidate 的顺序问题。
import io

HELPER = '''
/* PL 走 S_AXI_HP0_FPD（非相干）。CPU 侧若用可缓存映射，会出现"写没落地就读到旧 0"
 * （实测 tmin=0 ⇒ 窗口错 ⇒ 看门狗超时 ERROR_CODE=9）。这里把共享缓冲区整体标成
 * non-cacheable，CPU 与 PL 直接看 DDR，不再依赖 flush/invalidate 顺序。 */
static void efhi_set_noncache(void)
{
    extern void Xil_SetTlbAttributes(INTPTR addr, u64 attrib);
    const u32 base = 0x01000000u;
    const u32 end  = 0x0A000000u;          /* EVT/APS/SCRATCH/OUT/GOLDEN 全覆盖 */
    for (u32 a = base; a < end; a += 0x200000u)      /* 2 MB 粒度 */
        Xil_SetTlbAttributes((INTPTR)a, NORM_NONCACHE);
}
'''


def patch(path):
    s = io.open(path, encoding='utf-8').read()
    if 'efhi_set_noncache' in s:
        print('exists:', path)
        return
    a = '#include "xil_printf.h"'
    assert a in s, 'include anchor miss: ' + path
    s = s.replace(a, '#include "xil_mmu.h"\n' + a + '\n' + HELPER, 1)
    i = s.find('int main(')
    assert i > 0, 'main miss: ' + path
    j = s.find('{', i)
    s = s[:j + 1] + '\n    efhi_set_noncache();   /* 共享缓冲区设为 non-cacheable */' + s[j + 1:]
    io.open(path, 'w', encoding='utf-8', newline='\n').write(s)
    print('patched:', path)


patch('fpga/vitis/efhi_test/src/main.c')
patch('fpga/vitis/ws/net_test/src/main.c')
