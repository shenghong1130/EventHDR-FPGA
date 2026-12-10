# ar_pend 改为 ar_hs 的 1 拍延迟：原来"握手置位、装载清零"，若装载条件长期不满足
# 就会永久为 1 ⇒ arready 恒 0 ⇒ DUT 卡在 R_AR（B200 档实测）。
import io

P = 'rtl/tb/axi_slv_ram.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

# 1) 去掉"握手置 1"
s = s.replace("        ar_pend <= 1'b1;\n", "")
# 2) 去掉"装载清 0"
s = s.replace("        ar_pend  <= 1'b0;\n", "")
# 3) 加统一的 1 拍延迟（放在 cyc 递增之后）
s = s.replace("      cyc <= cyc + 1;\n", "      cyc <= cyc + 1;\n      ar_pend <= ar_hs;          // AR 握手后仅屏蔽 1 拍（复刻旧模型 ar_hs_q）\n")

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('ar_pend -> 1-cycle pulse' if s != orig else 'no change')
