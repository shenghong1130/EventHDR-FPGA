import io, os, glob

# 找金标
cands = []
for root in [r'd:\1.Project\3DGS\DVS_camera']:
    for p in glob.glob(os.path.join(root, '**', 'out_golden_real', 'frame_w0', 'event_int8_hwc.bin'), recursive=True):
        cands.append(p)
print('golden candidates:', cands[:3])

if cands:
    b = open(cands[0], 'rb').read()
    print('size =', len(b))
    s = 380325
    print('golden[%d..%d] =' % (s, s + 15), ' '.join('%02X' % x for x in b[s:s+16]))
    print('golden[%d..%d] =' % (s - 8, s - 1), ' '.join('%02X' % x for x in b[s-8:s]))
    nz = sum(1 for x in b if x)
    n3f = sum(1 for x in b if x == 0x3F)
    print('non-zero bytes =', nz, ' 0x3F count =', n3f)
    # 差异处附近有多少连续 0x3F
    i = s
    while i > 0 and b[i-1] == 0x3F:
        i -= 1
    j = s
    while j < len(b) and b[j] == 0x3F:
        j += 1
    print('continuous 0x3F run around diff: [%d..%d) len=%d' % (i, j, j - i))
    print('diff offset within run =', s - i)
