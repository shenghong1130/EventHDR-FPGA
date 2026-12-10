import io

P = 'fpga/vitis/efhi_test/src/main.c'
s = io.open(P, encoding='utf-8').read()

old = """    /* ---------- L2：板内比对 ---------- */
    unsigned fidx = 0xFFFFFFFFu, fexp = 0, fgot = 0;
    if (cmp && ok) {
        xil_printf("L2: 比对金标 ...\\r\\n");
        res->vox_a_diff = diff_bytes(A_SCRA,  A_GVOX, SZ_SCRATCH, 0, &fidx, &fexp, &fgot);
        res->vox_b_diff = diff_bytes(A_SCRB,  A_GVOX, SZ_SCRATCH, 3, &fidx, &fexp, &fgot);
        res->evt_diff   = diff_bytes(A_EVOUT, A_GEVT, SZ_EVOUT,  1, &fidx, &fexp, &fgot);
        res->ldr_diff   = diff_bytes(A_LDROUT, A_GLDR, SZ_LDR,   2, &fidx, &fexp, &fgot);
        res->first_bad_idx = fidx; res->first_bad_exp = fexp; res->first_bad_got = fgot;
"""

new = """    /* ---------- L2：板内比对 ---------- */
    /* ★ 2026-10-21：各区域**分别**记录首差（原来共用 fidx/fexp/fgot ⇒ 只剩最后一个
     *   有差异区域的现场，event 的首差被后面覆盖，看不到）。 */
    unsigned fidx = 0xFFFFFFFFu, fexp = 0, fgot = 0;
    unsigned fidx_a = 0xFFFFFFFFu, fexp_a = 0, fgot_a = 0;
    unsigned fidx_b = 0xFFFFFFFFu, fexp_b = 0, fgot_b = 0;
    unsigned fidx_e = 0xFFFFFFFFu, fexp_e = 0, fgot_e = 0;
    unsigned fidx_l = 0xFFFFFFFFu, fexp_l = 0, fgot_l = 0;
    if (cmp && ok) {
        xil_printf("L2: 比对金标 ...\\r\\n");
        res->vox_a_diff = diff_bytes(A_SCRA,   A_GVOX, SZ_SCRATCH, 0, &fidx_a, &fexp_a, &fgot_a);
        res->vox_b_diff = diff_bytes(A_SCRB,   A_GVOX, SZ_SCRATCH, 3, &fidx_b, &fexp_b, &fgot_b);
        res->evt_diff   = diff_bytes(A_EVOUT, A_GEVT,  SZ_EVOUT,  1, &fidx_e, &fexp_e, &fgot_e);
        res->ldr_diff   = diff_bytes(A_LDROUT, A_GLDR,  SZ_LDR,    2, &fidx_l, &fexp_l, &fgot_l);
        if (fidx_a != 0xFFFFFFFFu) { fidx = fidx_a; fexp = fexp_a; fgot = fgot_a; }
        else if (fidx_e != 0xFFFFFFFFu) { fidx = fidx_e; fexp = fexp_e; fgot = fgot_e; }
        else if (fidx_b != 0xFFFFFFFFu) { fidx = fidx_b; fexp = fexp_b; fgot = fgot_b; }
        else if (fidx_l != 0xFFFFFFFFu) { fidx = fidx_l; fexp = fexp_l; fgot = fgot_l; }
        res->first_bad_idx = fidx; res->first_bad_exp = fexp; res->first_bad_got = fgot;
        xil_printf("    [A ] off=%u exp=%02x got=%02x\\r\\n", fidx_a, fexp_a, fgot_a);
        xil_printf("    [E ] off=%u exp=%02x got=%02x\\r\\n", fidx_e, fexp_e, fgot_e);
        xil_printf("    [B ] off=%u exp=%02x got=%02x\\r\\n", fidx_b, fexp_b, fgot_b);
        xil_printf("    [L ] off=%u exp=%02x got=%02x\\r\\n", fidx_l, fexp_l, fgot_l);
"""

assert old in s, 'L2 block anchor miss'
s = s.replace(old, new, 1)
io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('per-region first-diff added')
