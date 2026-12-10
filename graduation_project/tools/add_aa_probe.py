import io

TARGETS = ['fpga/vitis/efhi_test/src/main.c', 'fpga/vitis/ws/efhi_test/src/main.c']

PREFILL = """    /* ★ 判别实验（2026-10-22）：把 EVENT_OUT 预填 0xAA，跑完看哪些字节【被 IP 写过】：
       · 头 512B 仍是 0xAA ⇒ IP 根本没写那 512B（写侧少写 / 写指针错）
       · 头 512B 变 0x00   ⇒ IP 写了 0（读侧吃进了脏/零数据）*/
    { unsigned int q; volatile unsigned char *p = (volatile unsigned char *)A_EVOUT;
      for (q = 0u; q < SZ_EVOUT; q++) p[q] = 0xAAu; }
    Xil_DCacheFlushRange(A_EVOUT, SZ_EVOUT);
    xil_printf("[aa] EVENT_OUT prefilled 0xAA\\r\\n");

"""

DUMP = """    /* ★ 判别实验：打印 5 个关键偏移的实际字节（0xAA=没写过，0x00=写成 0）*/
    { volatile unsigned char *p = (volatile unsigned char *)A_EVOUT;
      xil_printf("    [D] 0=%02X 512=%02X 380325=%02X 380837=%02X 2399488=%02X 2399999=%02X\\r\\n",
                 p[0], p[512], p[380325], p[380837], p[2399488], p[2399999]); }

"""

for P in TARGETS:
    s = io.open(P, encoding='utf-8', errors='ignore').read()
    if '[aa] EVENT_OUT prefilled' in s:
        print(P, 'already patched')
        continue

    anchor_run = '    Xil_DCacheFlushRange(A_SCRA,   SZ_SCRATCH);'
    assert anchor_run in s, 'run anchor miss in ' + P
    s = s.replace(anchor_run, PREFILL + anchor_run, 1)

    anchor_nz = '    if (nzi == 0u) xil_printf("    [E] nz: NONE\\r\\n");'
    if anchor_nz in s:
        s = s.replace(anchor_nz, anchor_nz + '\n' + DUMP, 1)
    else:
        # 退路：插在 [E] nz 的 for 循环结束后（用右花括号定位）
        idx = s.find('[E] nz %u = %02X')
        assert idx > 0, 'nz anchor miss in ' + P
        # 找到该 for 循环后的第一个 "    }"
        j = s.find('\n    }', idx)
        assert j > 0
        j += len('\n    }')
        s = s[:j] + '\n' + DUMP.rstrip('\n') + s[j:]

    io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
    print(P, 'patched')
