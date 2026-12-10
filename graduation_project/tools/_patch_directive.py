import io
p="fpga/rebuild_all.tcl"
s=io.open(p,encoding="utf-8").read()
if "STEPS.ROUTE_DESIGN.ARGS.DIRECTIVE" not in s:
    s=s.replace("launch_runs impl_1 -to_step write_bitstream -jobs 8",
"""# ??178?2026-11-02??????????? hold ???????overlaps 9?1455??
#   ?????????/????????????
catch { set_property STEPS.PHYS_OPT_DESIGN.ARGS.DIRECTIVE AggressiveExplore [get_runs impl_1] }
catch { set_property STEPS.ROUTE_DESIGN.ARGS.DIRECTIVE Explore [get_runs impl_1] }
launch_runs impl_1 -to_step write_bitstream -jobs 8""")
    io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("directive patched:", "AggressiveExplore" in s)
