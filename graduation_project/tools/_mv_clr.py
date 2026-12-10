import io,re
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
# ?????????? "  // ?177" ? "  int unsigned p_aps = 1;" ???
m=re.search(r"  // ?177?? UI ??.*?\n  int unsigned p_aps = 1;", s, re.S)
if m:
    block=m.group(0).replace("  int unsigned p_aps = 1;","")
    s=s.replace(m.group(0),"  int unsigned p_aps = 1;")
    # ?? ui_async_bridge ????
    s=s.replace("  // ------------------------------------------------ ui_async_bridge",
                block+"\n  // ------------------------------------------------ ui_async_bridge",1)
    io.open(p,"w",encoding="utf-8",newline="\n").write(s)
    print("block moved")
else:
    print("block not found")
