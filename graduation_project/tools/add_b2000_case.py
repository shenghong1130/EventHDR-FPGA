# A 档增加一个极端档：+DDR_B_LAT=2000（真板实测最坏写响应 2047 拍）
import io

P = 'tools/run_matrix.py'
s = io.open(P, encoding='utf-8').read()

old = '("R1B31", "+DDR_R_LAT=1 +DDR_B_LAT=31 +DDR_W_PIPE")]'
new = ('("R1B31", "+DDR_R_LAT=1 +DDR_B_LAT=31 +DDR_W_PIPE"),\n'
       '                     ("B2000", "+DDR_B_LAT=2000 +DDR_W_PIPE")]')

if old not in s:
    print('MISS anchor')
else:
    s = s.replace(old, new)
    io.open(P, 'w', encoding='utf-8', newline='').write(s)
    print('B2000 case added')
