import io, os, re
ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
p = os.path.join(ROOT, "docs", "接口与寄存器定义.md")
lines = io.open(p, encoding="utf-8").read().splitlines()
n = 0
for i, l in enumerate(lines):
    if "0x78/0x7C" in l and "EVT_ADDR" in l:
        lines[i] = "| **`0x78/0x7C`** | **`EVT_ADDR`** | RW（可回读） | **全帧（67 ms）事件流起始字节地址** ✓（v2：PS 给**全帧基址** ⇒ **由 IP 自行定位窗**，宏 `EVT_SEEK`，默认关闭 ✓） |"; n += 1
    elif re.search(r"\|\s*`?0x80`?\s*\|", l) and "REC_COUNT" in l:
        lines[i] = "| **`0x80`** | **`REC_COUNT`** | RW（可回读） | **全帧记录条数** ✓（16 B/条；frame 649,764 / frame1 657,154）—— v2 起**非**\"窗内条数\" ✗ |"; n += 1
    elif "WINDOW_START / EVT_ADDR" in l:
        lines[i] = l.replace("WINDOW_START / EVT_ADDR / REC_COUNT", "**`WINDOW_END`** / **全帧** `EVT_ADDR` / **全帧** `REC_COUNT`"); n += 1
    elif "APS 4K→720p 缩放" in l or "APS 4K→720P 缩放" in l:
        lines[i] = re.sub(r"APS 4K→720p? 缩放.*$", "APS 4K→720P 缩放 | **由 FPGA（IP）做** ✓（`FLAGS[2]=RESIZE3X3`，等价 cv::resize INTER_AREA ✓） |", l); n += 1
io.open(p, "w", encoding="utf-8").write("\n".join(lines) + "\n")
print("  补命中 %d 处 ✓" % n)
