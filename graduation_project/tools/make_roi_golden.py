import os, numpy as np
D = r"D:\1.Project\3DGS\DVS_camera\data\frame"
res = np.frombuffer(open(os.path.join(D, "aps_frame_resized.raw"), "rb").read(), dtype=np.uint8).reshape(720,1280,3)
roi = res[60:660, 240:1040, :]
# FLAGS 含 INPUT_BGR ⇒ DUT 输出 RGB ⇒ 金标按 BGR→RGB 交换（通道反序）✓
roi = roi[:, :, ::-1]
out = os.path.join("msim", "sim4k", "ldr_golden_0000.bin")
open(out, "wb").write(np.ascontiguousarray(roi).tobytes())
print("  ROI 金标（已交换通道）:", os.path.getsize(out), "B")
