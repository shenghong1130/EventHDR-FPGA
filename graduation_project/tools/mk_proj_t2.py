# 生成 "第二套工程目录" 变体，绕开被残留 vivado 进程锁住的 fpga/vivado_proj
import io, os

pairs = [('fpga/create_project.tcl', 'fpga/create_project_t2.tcl'),
         ('fpga/run_impl.tcl',      'fpga/run_impl_t2.tcl')]

for src, dst in pairs:
    s = io.open(src, encoding='utf-8', errors='ignore').read()
    s = s.replace('vivado_proj', 'vivado_proj_t2')
    io.open(dst, 'w', encoding='utf-8', newline='').write(s)
    print('made', dst, len(s))
