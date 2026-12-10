import struct, sys
def dump(p, n):
    d=open(p,"rb").read(n*16)
    rs=[struct.unpack_from("<HHB3xQ", d, i*16) for i in range(len(d)//16)]
    ts=[r[3] for r in rs]
    print(p, "n=",len(rs), "t=[",min(ts),max(ts),"] first3=",[ (r[0],r[1],r[3]) for r in rs[:3]])
dump("out_golden/events_event2d.bin", 2000)
dump("out_golden_real/frame_w0/events_event2d.bin", 2000)
dump("out_golden/evt_small_512.bin", 512)
