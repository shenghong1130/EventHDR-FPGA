import io

SRC = 'fpga/vitis/efhi_test/src/main.c'
s = io.open(SRC, encoding='utf-8').read()
assert '[E] nz' not in s, 'already present'

anchor = '        xil_printf("    event: diff=%u   ldr: diff=%u\\r\\n", res->evt_diff, res->ldr_diff);'
assert anchor in s, 'anchor miss'

blk = '''        /* ★ 零成本判别：EVENT_OUT 里到底有没有非零字节？
         *   全 0      ⇒ 量化器没产出（读 scratch 读到 0 / 读错地址）
         *   5 个但位置偏 ⇒ 写地址推进错
         *   正好 380325 ⇒ 比对逻辑本身有问题 */
        {
            unsigned nzi = 0u, q;
            xil_printf("    [E] nz:");
            for (q = 0u; q < 2400000u && nzi < 8u; q++) {
                unsigned char v = *(volatile unsigned char *)(A_EVOUT + q);
                if (v != 0u) { xil_printf(" %u=%02X", q, v); nzi++; }
            }
            if (nzi == 0u) xil_printf(" NONE");
            xil_printf("\\r\\n");
        }
'''

s = s.replace(anchor, blk + anchor, 1)
io.open(SRC, 'w', encoding='utf-8', newline='\n').write(s)
print('nz scan inserted into source')

io.open('fpga/vitis/ws/efhi_test/src/main.c', 'w', encoding='utf-8', newline='\n').write(s)
print('synced to ws')
