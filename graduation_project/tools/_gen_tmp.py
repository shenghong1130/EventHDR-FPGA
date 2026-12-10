import struct
n = 512
with open("out_golden/evt_small_512.bin","wb") as f:
    for i in range(n):
        x = 240 + (i*37) % 800
        y = 60 + (i*53) % 600
        f.write(struct.pack("<HHB3xQ", x, y, i & 1, i))
import os
print("size", os.path.getsize("out_golden/evt_small_512.bin"), "=", os.path.getsize("out_golden/evt_small_512.bin")//16, "records")
