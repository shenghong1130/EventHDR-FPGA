import io

P = 'fpga/BIT_LOG.md'
s = io.open(P, encoding='utf-8').read()

s += """

## 2026-10-21 板上 ERR_AXI 根因定案（分支 feature/sc-single-beat）

**现象**：`ERROR_CODE=1`（BRESP 非 OKAY 173 次 / RRESP 90 次 / 孤儿 B = 0）。

**定位链**：
1. 现有首错捕获**归属不可信**（B 回来时用 `wr_addr_q` 取址，而写通路最多 16 笔在飞）⇒ 只拿到 2 个可用写样本
2. 两个样本 `0x0517_3694` / `0x0517_36A0` 都在 **SCRATCH_A**（只被 SC 写），且 `&0x1F = 0x14`
   （**4B 对齐、非 32B 对齐**）⇒ 排除 OUT 写（必 32B 对齐）⇒ 指向 **SC 的 4 字节窄写**
3. 静态逐一排除：字节通道落位（与 AXI4 语义一致）、lane 被后续请求覆盖、2-beat 跨 4KB、地址越界、几何非法
4. **判别实验**（分支 `feature/sc-single-beat`）：SC 改成「lo/hi 各一笔 4B 单笔事务」
   （`sc_2beat_ok = !SC_SINGLE_BEAT && (addr[11:0] != 0xFFC)`，`SC_SINGLE_BEAT = 1`）

**结果**：

| | SC 2-beat 合并 | SC 单笔 |
|---|---|---|
| ERROR_CODE | 1 | **0** |
| ACCEPTED | 48562 | 48562 |
| 板上耗时 | 58 ms | 87 ms（AR 数翻倍） |
| 仿真 A 档 | 25.84/33.58/55.79 ms | 30.77/44.78/61.00 ms（**数据逐位一致**） |

**结论**：PS/互连**拒绝 2-beat 合并的 4 字节窄写**（`awlen=1`、`awsize=2`）；单笔 4B 事务全部被接受。
⇒ 保留单笔模式。**下一步做性能回收**：SC 读是否也可保留 2-beat（只把写改单笔）——
   若读不报错，可把 87 ms 压回约 60 ms。

**已知遗留**：mux 独立自测 `tb_axi_mux_selfcheck.sv` 仍有 8 项 FAIL（SC 单笔用例样本为空：
EV 阶段后 `ifq` 残留 1 条 ⇒ `ifq_empty=0` ⇒ SC 拿不到授权）。与本次 ERR_AXI 无关，
但**未修复前该 TB 不算全绿**。
"""

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('log updated')
