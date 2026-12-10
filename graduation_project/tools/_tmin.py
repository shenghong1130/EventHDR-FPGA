import struct, os
p = "out_golden_real/frame_w0/events_event2d.bin"
n = os.path.getsize(p)//16
d = open(p,"rb").read()
tmin = min(struct.unpack_from("<HHB3xQ", d, i*16)[3] for i in range(n))
print("nrec=", n, "tmin=", tmin, "t_end=", tmin+10000)
