# 修复「上一遍的迟到 beat 被下一遍吃掉」：
#   板上实测：累加遍的最后 2 个 AR 在慢 B 下迟到，到达时量化遍已开始 ⇒
#   量化遍多收 64 拍 ⇒ event_int8 输出写地址提前 512 字节（金标 380325 → IP 380837）。
#   修法：每遍收满 total_beats 后，多余的 rd_valid 一律丢弃（rd_take 门控）。
import io

P = 'rtl/rtl/absmax_quant.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

# 1) 新增 rd_take
anchor = '//   做法：请求"整组"发（FIFO 余量 ≥ GRP_BEATS 才发 AR → rd_valid 必被接收，不会丢拍）；'
assert anchor in s, 'anchor miss'
if 'rd_take' not in s:
    i = s.find(anchor)
    j = s.find('\n', i) + 1
    s = s[:j] + (
        "  // ★ 2026-10-22 板上实测：上一遍的末尾 AR 在慢 B 下迟到，beat 到达时下一遍已开始\n"
        "  //   ⇒ 下一遍多收 64 拍 ⇒ 输出写地址提前 512 字节。这里按\"本遍总量\"门控：\n"
        "  //   收满 total_beats 之后的多余 beat 一律丢弃。\n"
        "  wire rd_take = rd_valid && (rd_cnt < total_beats);\n") + s[j:]

# 2) 三处使用点替换
s = s.replace('        if (rd_valid) begin', '        if (rd_take) begin')
s = s.replace('      if (rd_valid) begin', '      if (rd_take) begin')
s = s.replace('rb_cnt <= rb_cnt + (rd_valid ? 4\'d1 : 4\'d0)', 'rb_cnt <= rb_cnt + (rd_take ? 4\'d1 : 4\'d0)')

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('rd_take applied | remaining rd_valid refs =', s.count('rd_valid'))
