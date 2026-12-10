import io

P = 'fpga/vitis/efhi_test/src/main.c'
s = io.open(P, encoding='utf-8').read()

anchor = '        xil_printf("    [L ] off=%u exp=%02x got=%02x\\r\\n", fidx_l, fexp_l, fgot_l);'
assert anchor in s, 'anchor miss'

add = anchor + """

        /* ★ 2026-10-21：把 event 首差附近的【IP 输出】与【金标】并排打印，
         *   直接量出那条 5-voxel 事件线的位移量（差几个字节 ⇒ 定位到错位的粒度）。 */
        if (fidx_e != 0xFFFFFFFFu && fidx_e >= 8) {
            xil_printf("    [E] IP@%u: ", fidx_e - 8);
            for (unsigned kk = 0; kk < 24; kk++) {
                volatile unsigned char *pp =
                    (volatile unsigned char *)(A_EVOUT + (fidx_e - 8) + kk);
                xil_printf("%02X ", *pp);
            }
            xil_printf("\\r\\n    [E] GLD@%u: ", fidx_e - 8);
            for (unsigned kk = 0; kk < 24; kk++) {
                volatile unsigned char *pp =
                    (volatile unsigned char *)(A_GEVT + (fidx_e - 8) + kk);
                xil_printf("%02X ", *pp);
            }
            xil_printf("\\r\\n");
        }"""

s = s.replace(anchor, add, 1)
io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('app: event diff surroundings print added')
