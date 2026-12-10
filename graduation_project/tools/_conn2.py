import io,re
p="rtl/rtl/efhi_preprocess_top.sv"
s=io.open(p,encoding="utf-8").read()
if ".dbg_abs_flags(" not in s:
    # ?? dbg_void_cnt ???????????
    m=re.search(r"^[ \t]*\.dbg_void_cnt\([^\n]*\n", s, re.M)
    if m:
        line=m.group(0)
        s=s.replace(line, line +
          "  .dbg_last_beats(abs_total_beats), .dbg_last_addr(abs_iss_cnt), .dbg_abs_flags(abs_flags),\n",1)
        io.open(p,"w",encoding="utf-8",newline="\n").write(s)
        print("connected after:", line.strip())
    else:
        print("anchor not found")
else:
    print("already connected")
