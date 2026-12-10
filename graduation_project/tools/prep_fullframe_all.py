import os, shutil
ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
DATA = r"D:\1.Project\3DGS\DVS_camera\data"
G = os.path.join(ROOT, "out_golden_real")
for w in ["frame_w0","frame_w1","frame_w6","frame1_w0","frame1_w3","frame1_w6"]:
    fr = "frame1" if w.startswith("frame1") else "frame"
    shutil.copyfile(os.path.join(DATA, fr, "dvs_events.bin"), os.path.join(G, w, "events_event2d.bin"))
    print(f"  [PREP] {w}: 全帧 {os.path.getsize(os.path.join(G,w,'events_event2d.bin'))//16} 条 ✓")
