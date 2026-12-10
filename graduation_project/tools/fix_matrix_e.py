# 修 stage_E：vsim 必须指定 design unit，否则跑的是上一次 elaborate 的设计
import io

P = 'tools/run_matrix.py'
s = io.open(P, encoding='utf-8').read()

old = '    t = vsim("run_slv.do", "", "mx_E.log")'
new = (
    '    subprocess.run(\'vsim -c -do "run -all; quit -f" work.tb_axi_slv_selfcheck'
    ' < NUL > "mx_E.log" 2>&1\', shell=True, cwd=MSIM)\n'
    '    t = open(os.path.join(MSIM, "mx_E.log"), encoding="utf-8", errors="ignore").read()'
)

if old not in s:
    print('MISS anchor')
else:
    s = s.replace(old, new)
    io.open(P, 'w', encoding='utf-8', newline='').write(s)
    print('stage_E fixed')
