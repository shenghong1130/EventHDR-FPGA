# 修 TB：
#   ① 4KB 跨界用例改成合法形态：@0xF00 读 32 拍（段 = 8 + 24）
#   ② 每次发请求前等 mux 回空闲（真实客户端一直持有 req，不会撞 R_AR）
import io

P = 'rtl/tb/tb_axi_mux_selfcheck.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

# ① 地址
s = s.replace("rd_check_scan(64'hFF0, 32);", "rd_check_scan(64'hF00, 32);")
s = s.replace("rd_check_scan(64'hFF0, 32);", "rd_check_scan(64'hF00, 32);")

# ② 等空闲
idle_task = """  task automatic wait_idle();
    int t = 0;
    while (((dut.rd_st != 0) || (dut.ifq_cnt != 0)) && t < 4000) begin
      @(posedge clk); t++;
    end
    repeat (2) @(posedge clk);
  endtask

"""
s = s.replace("  // 读 n 拍，检查每拍数据", idle_task + "  // 读 n 拍，检查每拍数据")

for t in ['rd_check_ev(64\'h100, 1);', 'rd_check_ev(64\'h140, 1);',
          'rd_check_scan(64\'hF00, 32);', 'rd_check_scan(64\'h2000, 32);',
          'rd_check_aps(64\'h3000, 3840);']:
    s = s.replace("    " + t, "    wait_idle();\n    " + t)

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('muxtb v2 fixed' if s != orig else 'no change')
