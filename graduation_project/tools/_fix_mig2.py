import io,re
p="rtl/rtl/mig_ui_master.sv"
s=io.open(p,encoding="utf-8").read()
pat=re.compile(r"wire\s+r_of_room\s*=\s*\(of_cnt\s*<\s*\(OF_AW\+1\)'\(OF_D\)\);")
if pat.search(s):
    s=pat.sub("""// ??171???????????????? of_cnt<OF_D??? pop ???? ? ???
  wire             r_out_now = (of_cnt != '0) && rd_ready;
  wire r_of_room   = ((of_cnt - (r_out_now ? 1'b1 : 0)) < (OF_AW+1)'(OF_D));""", s, count=1)
    print("r_of_room patched")
else:
    print("r_of_room NOT found")
pat2=re.compile(r"\(r_todo == '0\)\s*; \s*\(r_pend == '0\)\s*&&\s*\(of_cnt == '0\)")
if pat2.search(s):
    s=pat2.sub("(r_todo == '0) && (r_rem == '0); (r_pend == '0) && (of_cnt == '0)", s, count=1)
    print("end-cond patched")
else:
    print("end-cond NOT found")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
