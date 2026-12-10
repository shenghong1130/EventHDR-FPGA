import io,re
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
m=re.search(r"  wire sel_clr.*?  assign ui_wr_commit[^\n]*\n", s, re.S)
if m and "ui_async_bridge #" in s:
    blk=m.group(0)
    s=s.replace(blk,"")
    s=s.replace("  ui_async_bridge #(", blk+"\n  ui_async_bridge #(",1)
    io.open(p,"w",encoding="utf-8",newline="\n").write(s)
    print("moved assigns, len",len(blk))
else:
    print("no match", bool(m), "ui_async_bridge #" in s)
