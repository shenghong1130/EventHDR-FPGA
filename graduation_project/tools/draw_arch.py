# -*- coding: utf-8 -*-
"""按 efhi_preprocess_top.sv 的实际例化画模块级架构图"""
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.patches import FancyBboxPatch, FancyArrowPatch

plt.rcParams['font.sans-serif'] = ['Microsoft YaHei', 'SimHei', 'DejaVu Sans']
plt.rcParams['axes.unicode_minus'] = False

fig, ax = plt.subplots(figsize=(15.5, 9.2), facecolor='white')
ax.set_xlim(0, 100); ax.set_ylim(0, 60); ax.axis('off')

def box(x, y, w, h, title, sub='', fc='#e8eaf6', ec='#3949ab', fs=11):
    ax.add_patch(FancyBboxPatch((x, y), w, h, boxstyle='round,pad=0.35,rounding_size=1.2',
                                fc=fc, ec=ec, lw=1.6))
    ax.text(x + w / 2, y + h - 1.9, title, ha='center', va='center', fontsize=fs, fontweight='bold')
    if sub:
        ax.text(x + w / 2, y + h / 2 - 1.6, sub, ha='center', va='center', fontsize=8.6, color='#37474f')

def ddr(x, y, w, h, title, sub):
    ax.add_patch(FancyBboxPatch((x, y), w, h, boxstyle='round,pad=0.3,rounding_size=1.0',
                                fc='#fff8e1', ec='#f9a825', lw=1.5, ls='--'))
    ax.text(x + w / 2, y + h - 2.2, title, ha='center', va='center', fontsize=10, fontweight='bold')
    ax.text(x + w / 2, y + h / 2 - 1.8, sub, ha='center', va='center', fontsize=8.4, color='#5d4037')

def arrow(p1, p2, txt='', color='#455a64', style='-|>', rad=0.0, fs=8.4):
    ax.add_patch(FancyArrowPatch(p1, p2, arrowstyle=style, mutation_scale=13,
                                 color=color, lw=1.5, connectionstyle=f'arc3,rad={rad}'))
    if txt:
        ax.text((p1[0] + p2[0]) / 2, (p1[1] + p2[1]) / 2 + 1.0, txt, ha='center', va='bottom',
                fontsize=fs, color=color)

# ---- 外框 ----
ax.add_patch(FancyBboxPatch((2, 4), 96, 52, boxstyle='round,pad=0.4,rounding_size=1.5',
                            fc='#f7f9fc', ec='#90a4ae', lw=1.2, ls='-'))
ax.text(2.8, 54.6, 'efhi_preprocess_top  (IP: efhi_preprocess_1.0)', fontsize=13,
        fontweight='bold', color='#263238')

# ---- 左：配置 ----
box(4, 40, 20, 11, 'ctrl_regs_axi_lite', 'u_ctrl\nAXI-Lite 寄存器\nROI / T / addr / HOT_EN…', fc='#eceff1', ec='#607d8b')
# ---- 事件通路 ----
box(28, 40, 22, 11, 'evt_reader', 'u_evt_reader\n顺序读 + 窗/ROI/热点过滤\naccepted / drop_roi / hot_drop')
box(54, 40, 17, 11, 'q12_weight', 'u_q12\nΔt → Q12 权重\nw_L / w_R (4096=1)')
box(75, 40, 21, 11, 'accum_engine ×4', 'u_eng[0..3] (generate)\nint32 饱和 RMW\n(bin_L / bin_R 两个节点)')

# ---- 中：两遍扫描 ----
box(28, 23, 30, 12, 'absmax_quant', 'u_absmax_quant\n第1遍：扫描 scratch → absmax（600,000 拍）\n'
                                    '第2遍：K=floor(2^38/M) 倒数乘 + 余数校正 → int8\n内含 quant_core + 39 拍串行除法')
box(75, 23, 21, 12, 'ldr_path', 'u_ldr\nAPS 行读（stride）\n3×3 盒式缩放（可选）\nBGR↔RGB 重排')

# ---- 底部：主口 ----
box(28, 6, 68, 12, 'axi_master_mux_multi', 'u_mux  ——  三主口仲裁（读写双状态机 + EV FIFO + SC 2-beat RMW）\n'
                                          '事件读 / SCAN 读 / SC-RMW / OUT 写 / APS 读  →  M_AXI (256-bit)')

# ---- DDR ----
ddr(4, 22, 20, 13, 'DDR (PS)', 'EVT 记录 10.4 MB\nAPS 帧 4K BGR\nSCRATCH_A/B 各 9.6 MB\nEVENT_OUT 2.4 MB\nLDR_OUT 1.44 MB')

# ---- 连线 ----
arrow((24, 45.5), (28, 45.5), 'cfg')
arrow((50, 45.5), (54, 45.5), 'x,y,p,t')
arrow((71, 45.5), (75, 45.5), 'w')
arrow((85.5, 40), (58, 36), '经 mux 写 scratch', rad=-0.16, style='-|>'
)
ax.text(72, 37.6, '', fontsize=8)
arrow((28, 28), (24, 28), '两遍读 scratch', rad=0)
arrow((38, 23), (45, 18), '读/写主口', rad=0.1)
arrow((84, 23), (84, 18), 'APS 读（经 mux）', rad=0)
arrow((33, 40), (33, 35), '事件读', rad=0)

# ---- 输出标注 ----
ax.text(60, 21.4, 'EVENT_OUT（int8 HWC 5×600×800）', fontsize=9, color='#c62828', ha='center')
ax.text(86, 21.4, 'LDR_OUT（RGB 600×800）', fontsize=9, color='#c62828', ha='center')

# ---- 时序/数据量标注 ----
ax.text(4, 16.5, '实测（一窗 10 ms）：事件段 78 ms · 扫描 12.7 ms · 量化+LDR ≈ 20 ms · 合计 112 ms',
        fontsize=9.4, color='#37474f')
ax.text(4, 14.0, 'PS 侧仅做：写 cfg → 置 START → 轮询 STATUS（IP 全程自主，AXI 主口 burst 搬数据）',
        fontsize=9.4, color='#37474f')

plt.tight_layout()
out = 'fpga/jtag/arch_efhi_preprocess.png'
fig.savefig(out, dpi=130, bbox_inches='tight')
print('saved:', out)
