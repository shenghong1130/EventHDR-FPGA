# 自动生成：真实数据 golden 逐窗回归（在 msim/ 下执行：vsim -c -do ../out_golden_real/run_all.do）
# frame_w0: t0=2786335 acc=48562 M=45175851
vsim -c -onfinish stop work.tb_efhi_preprocess +GOLDEN_DIR=../out_golden_real/frame_w0 +MAX_CYCLES=60000000 +LDR_FRAME=frame
run -all
# frame_w1: t0=2796335 acc=48514 M=45212976
vsim -c -onfinish stop work.tb_efhi_preprocess +GOLDEN_DIR=../out_golden_real/frame_w1 +MAX_CYCLES=60000000 +LDR_FRAME=frame
run -all
# frame_w6: t0=2846335 acc=33978 M=45073325
vsim -c -onfinish stop work.tb_efhi_preprocess +GOLDEN_DIR=../out_golden_real/frame_w6 +MAX_CYCLES=60000000 +LDR_FRAME=frame
run -all
# frame1_w0: t0=2915303 acc=38310 M=26893630
vsim -c -onfinish stop work.tb_efhi_preprocess +GOLDEN_DIR=../out_golden_real/frame1_w0 +MAX_CYCLES=60000000 +LDR_FRAME=frame1
run -all
# frame1_w3: t0=2945303 acc=38244 M=26893880
vsim -c -onfinish stop work.tb_efhi_preprocess +GOLDEN_DIR=../out_golden_real/frame1_w3 +MAX_CYCLES=60000000 +LDR_FRAME=frame1
run -all
# frame1_w6: t0=2975303 acc=27053 M=26651694
vsim -c -onfinish stop work.tb_efhi_preprocess +GOLDEN_DIR=../out_golden_real/frame1_w6 +MAX_CYCLES=60000000 +LDR_FRAME=frame1
run -all
quit -f
