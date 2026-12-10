import struct
d = open("out_golden/evt_small_512.bin","rb").read()
assert len(d) == 8192, len(d)
lines = []
base = 0x01000000
for i in range(0, len(d), 4):
    w = struct.unpack_from("<I", d, i)[0]
    lines.append("mwr -force 0x%08X 0x%08X" % (base + i, w))
open("fpga/jtag/_load_evt.tcl","w").write("\n".join(lines) + "\n")
print("wrote", len(lines), "mwr lines")
