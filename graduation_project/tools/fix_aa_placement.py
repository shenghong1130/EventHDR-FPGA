import io

DUMP_BAD = """    /* ★ 判别实验：打印 5 个关键偏移的实际字节（0xAA=没写过，0x00=写成 0）*/
    { volatile unsigned char *p = (volatile unsigned char *)A_EVOUT;
      xil_printf("    [D] 0=%02X 512=%02X 380325=%02X 380837=%02X 2399488=%02X 2399999=%02X\\r\\n",
                 p[0], p[512], p[380325], p[380837], p[2399488], p[2399999]); } else if (cmp) {
        xil_printf("L2: 跳过（L1 未通过）\\r\\n");
    }
"""

DUMP_GOOD = """    else if (cmp) {
        xil_printf("L2: 跳过（L1 未通过）\\r\\n");
    }

    /* ★ 判别实验：打印 5 个关键偏移的实际字节（0xAA=没写过，0x00=写成 0）*/
    { volatile unsigned char *p = (volatile unsigned char *)A_EVOUT;
      xil_printf("    [D] 0=%02X 512=%02X 380325=%02X 380837=%02X 2399488=%02X 2399999=%02X\\r\\n",
                 p[0], p[512], p[380325], p[380837], p[2399488], p[2399999]); }
"""

NZ_BAD = """                unsigned v = (unsigned)(*(volatile unsigned char *)(0x07000000u + q));"""
NZ_GOOD = """                unsigned v = (unsigned)(*(volatile unsigned char *)(A_EVOUT + q));"""

for P in ['fpga/vitis/efhi_test/src/main.c', 'fpga/vitis/ws/efhi_test/src/main.c']:
    s = io.open(P, encoding='utf-8', errors='ignore').read()
    if DUMP_BAD in s:
        s = s.replace(DUMP_BAD, DUMP_GOOD, 1)
        print(P, ': dump moved after if/else chain')
    elif '[D] 0=%02X' in s:
        print(P, ': dump already in place')
    else:
        print(P, ': DUMP anchor not found!')
    if NZ_BAD in s:
        s = s.replace(NZ_BAD, NZ_GOOD, 1)
        print(P, ': nz scan uses A_EVOUT (no int->ptr warning)')
    io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('done')
