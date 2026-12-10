import subprocess, os
ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
old = subprocess.run(["git","show","HEAD:out_golden_real/frame1_w0/events_event2d.bin"], cwd=ROOT, capture_output=True).stdout
new = open(os.path.join(ROOT,"out_golden_real","frame1_w0","events_event2d.bin"),"rb").read()
import struct
def rec(b,i): 
    x,y,p = struct.unpack_from("<HHB", b, i*16); t = struct.unpack_from("<Q", b, i*16+8)[0]; return x,y,p,t
print(f"  旧切片 {len(old)}B = {len(old)//16} 条 ；新全帧 {len(new)}B = {len(new)//16} 条")
for i in [0,1,2]:
    print(f"    旧[{i}] = {rec(old,i)}")
    print(f"    新[{i}] = {rec(new,i)}")
# 旧切片首记录在新全帧里的位置
t0 = rec(old,0)[3]
idx = next(i for i in range(len(new)//16) if rec(new,i)[3] >= t0)
print(f"  旧首 ts={t0} 在新全帧中的首个 ≥ 该 ts 的索引 = {idx}  ⇒ 旧首记录 {'是' if idx==0 or rec(new,idx)[3]==t0 else '不是'} 窗起点")
print(f"  旧切片记录是否与 新全帧[同索引] 逐条相同：{old[0:1600] == new[0:1600]}（仅前 100 条比较）")
