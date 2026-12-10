# -*- coding: utf-8 -*-
"""
patch_aps_throttle.py —— 给 APS 发起加节流，避免 APS 长期占用 IFQ 把 EV 饿死（台账 §41）

现象: native 整机 accepted=30 卡在 T_EVT, sc_gnt=0
根因: APS 发起条件里 "(ev_cnt != 0) 就让 APS 进"，导致 EV 缓冲满时 APS 持续占读通道，
      EV 反而永远排不空；而 SC 授权要求 ifq_cnt != 15 ⇒ SC 也拿不到槽位。

改法: APS 连续发起 >=4 段、且 EV 仍有待读(ev_cnt!=0) 时，先让 EV 一次；
       EV 一旦发出 AR(ar_src_iss_q==0) 就把计数清零。
      EV 完全空闲时 APS 不受节流（否则 LDR 会被无谓拖住）。
"""
import io, sys

P = r"d:/1.Project/3DGS/DVS_camera/fpga_preprocess_ip/rtl/rtl/axi_master_mux_multi.sv"

EDITS = []

# 1) 声明计数器
EDITS.append((
    "  logic        aps_last_seg;      // 本段是否为整行的最后一段（发 AR 时锁存，之后不再变）",
    "  logic        aps_last_seg;      // 本段是否为整行的最后一段（发 AR 时锁存，之后不再变）\n"
    "  logic [2:0]  aps_burst_cnt;     // APS 连续发起段数（用于让行节流，台账 §41）"
))

# 2) reset（在 AR 受理那个 always_ff 的复位分支里）
EDITS.append((
    "      aps_ctx_active<= 1'b0;",
    "      aps_ctx_active<= 1'b0;\n"
    "      aps_burst_cnt <= 3'd0;"
))

# 3) 受理时计数：APS +1（封顶），EV 清零
EDITS.append((
    "              if (aps_rem_q <= (32'(seg_len_iss_q) + 32'd1)) aps_ctx_active <= 1'b0;",
    "              if (aps_rem_q <= (32'(seg_len_iss_q) + 32'd1)) aps_ctx_active <= 1'b0;\n"
    "              // APS 节流计数（台账 §41）：连续 4 段后必须让 EV 一次\n"
    "              if (aps_burst_cnt != 3'd7) aps_burst_cnt <= aps_burst_cnt + 3'd1;"
))

# 4) EV 拿到通道 ⇒ 复位节流；并把节流条件加进 APS 发起
EDITS.append((
    "              if (rd_rem_q <= (32'(seg_len_iss_q) + 32'd1)) rd_active <= 1'b0;",
    "              if (rd_rem_q <= (32'(seg_len_iss_q) + 32'd1)) rd_active <= 1'b0;\n"
    "              aps_burst_cnt <= 3'd0;      // EV 拿到读通道 ⇒ 复位 APS 节流"
))

EDITS.append((
    "          end else if (aps_rd_req && !aps_ctx_active && ifq_empty &&\n"
    "                       (!(rd_active && (rd_rem_q != 32'd0)) || (ev_cnt != 5'd0))) begin",
    "          // ★APS 节流（台账 §41）：连续 >=4 段且 EV 仍有待读时先让 EV，\n"
    "          //   否则 APS 会长期占满 IFQ ⇒ SC 拿不到槽位(sc_gnt=0) ⇒ 事件饿死。\n"
    "          //   EV 完全空闲时不受节流，避免无谓拖住 LDR。\n"
    "          end else if (aps_rd_req && !aps_ctx_active && ifq_empty &&\n"
    "                       !((aps_burst_cnt >= 3'd4) && (ev_cnt != 5'd0)) &&\n"
    "                       (!(rd_active && (rd_rem_q != 32'd0)) || (ev_cnt != 5'd0))) begin"
))


def main():
    with io.open(P, "r", encoding="utf-8") as f:
        s = f.read()
    n = 0
    for old, new in EDITS:
        if old not in s:
            print("MISS: %s" % old.strip().splitlines()[0][:70])
            continue
        s = s.replace(old, new, 1)
        n += 1
    with io.open(P, "w", encoding="utf-8", newline="") as f:
        f.write(s)
    print("applied %d/%d" % (n, len(EDITS)))
    return 0 if n == len(EDITS) else 2


if __name__ == "__main__":
    sys.exit(main())
