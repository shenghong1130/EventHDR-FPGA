# 清理 skid 方案残留（改用"冻结消费"即可，管线在飞 3 拍 < GRP_BEATS=4）
import io

P = 'rtl/rtl/absmax_quant.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

s = s.replace("      skid_v     <= 1'b0;\n", "")
s = s.replace(" && !skid_v) begin", ") begin")

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('cleaned' if s != orig else 'no change')
