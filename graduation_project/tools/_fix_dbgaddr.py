import io
# 1) ctrl_regs?? ?170 ???? 0x120/0x124/0x128??? 0x12C ????
p="rtl/rtl/ctrl_regs_axi_lite.sv"
s=io.open(p,encoding="utf-8").read()
s=s.replace("""        12'h240:                 s_axi_rdata <= dbg_ui_asked;
        12'h250:                 s_axi_rdata <= dbg_ui_seen;
        12'h260:                 s_axi_rdata <= dbg_ui_snap;""",
"""        // ??172?0x240 ?????????? IP ??? 0x1FF ????
        //  ???????? 0x1xx ??0x12C ?**????**?
        //  ????? 0x5A5A0001???????????????????????
        12'h120:                 s_axi_rdata <= dbg_ui_asked;
        12'h124:                 s_axi_rdata <= dbg_ui_seen;
        12'h128:                 s_axi_rdata <= dbg_ui_snap;
        12'h12C:                 s_axi_rdata <= 32'h5A5A_0001;   // ??????
        12'h240:                 s_axi_rdata <= dbg_ui_asked;
        12'h250:                 s_axi_rdata <= dbg_ui_seen;
        12'h260:                 s_axi_rdata <= dbg_ui_snap;""")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("ctrl_regs patched:", "0x5A5A" in s)
# 2) tcl??? 0x120/124/128 + 0x12C
p2="fpga/jtag/board_B_appflow.tcl"
t=io.open(p2,encoding="utf-8").read()
t=t.replace("0xA0000240","0xA0000120").replace("0xA0000250","0xA0000124").replace("0xA0000260","0xA0000128")
t=t.replace("rd UI_RD_SNAP      0xA0000128","rd UI_RD_SNAP      0xA0000128\nrd SELFTEST_12C    0xA000012C")
io.open(p2,"w",encoding="utf-8",newline="\n").write(t)
print("tcl patched:", "0xA0000120" in t and "SELFTEST" in t)
