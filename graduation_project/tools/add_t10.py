# 给自测 TB 追加 T10：2-beat 窄传输（SC RMW 形态，arsize=2/arlen=1）
import io

T = 'rtl/tb/tb_axi_slv_selfcheck.sv'
t = io.open(T, encoding='utf-8').read()

anchor = '    $display("[st] SUMMARY pass=%0d fail=%0d", pass, fail);'
T10 = r'''    // ---------------- T10 2-beat 窄写（SC RMW 形态）----------------
    //   A=0x1AC：beat0 落 0x1AC(lane12)、beat1 落 0x1B0(lane16)
    begin
      bit ok;
      for (int i = 0; i < MEM_B; i++) mem[i] = 8'h00;
      awaddr = 64'h1AC; awlen = 8'd1; awsize = 3'd2; awvalid = 1'b1;
      @(posedge clk); while (!awready) @(posedge clk); awvalid = 1'b0;
      // beat0
      wdata = '0; wstrb = '0;
      for (int k = 0; k < 4; k++) begin wdata[(12+k)*8 +: 8] = 8'hA0 + 8'(k); wstrb[12+k] = 1'b1; end
      wlast = 1'b0; wvalid = 1'b1;
      @(posedge clk); while (!wready) @(posedge clk);
      // beat1
      wdata = '0; wstrb = '0;
      for (int k = 0; k < 4; k++) begin wdata[(16+k)*8 +: 8] = 8'hB0 + 8'(k); wstrb[16+k] = 1'b1; end
      wlast = 1'b1; wvalid = 1'b1;
      @(posedge clk); while (!wready) @(posedge clk);
      wvalid = 1'b0; wlast = 1'b0;
      while (!bvalid) @(posedge clk); @(posedge clk);
      ok = (mem[20'h1AC] === 8'hA0) && (mem[20'h1AF] === 8'hA3) &&
           (mem[20'h1B0] === 8'hB0) && (mem[20'h1B3] === 8'hB3);
      ck("T10 2-beat 窄写分落两处", ok);
      if (!ok)
        $display("[st]   got: %h %h %h %h | %h %h %h %h  (expect A0 A1 A2 A3 | B0 B1 B2 B3)",
                 mem[20'h1AC], mem[20'h1AD], mem[20'h1AE], mem[20'h1AF],
                 mem[20'h1B0], mem[20'h1B1], mem[20'h1B2], mem[20'h1B3]);
    end

'''
if anchor not in t:
    print('MISS anchor')
t = t.replace(anchor, T10 + anchor)
io.open(T, 'w', encoding='utf-8', newline='').write(t)
print('T10 added')
