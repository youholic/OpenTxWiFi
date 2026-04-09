module ifft_stage #(
    parameter LGSPAN   = 5,
    parameter COEFFILE = "icmem_64.mem"
)(
    input  wire        i_clk,
    input  wire        i_reset,
    input  wire        i_ce,
    input  wire        i_sync,
    input  wire [31:0] i_data,
    output wire [31:0] o_data,
    output wire        o_sync
);
    
parameter IWIDTH = 16;
parameter CWIDTH = 20;

// --- 1. 同步与计数器生成 ---
reg i_sync_reg;
always @(posedge i_clk) begin
    if(i_reset) i_sync_reg <= 1'b0;
    else if(i_ce && i_sync) i_sync_reg <= 1'b1;
end
wire started = i_sync_reg || i_sync;

reg  [LGSPAN:0] cnt;
always @(posedge i_clk) begin
    if (i_reset) cnt <= 0;
    else if (i_ce && started) cnt <= cnt + 1;
end

// --- 2. 基于 P=3 流水线的时序对齐 ---
reg [LGSPAN:0] cnt_p1, cnt_p2, cnt_p3;
reg [31:0]     in_p1,  in_p2,  in_p3;
always @(posedge i_clk) begin
    if (i_ce) begin
        cnt_p1 <= cnt;        cnt_p2 <= cnt_p1;     cnt_p3 <= cnt_p2;
        in_p1  <= i_data;     in_p2  <= in_p1;      in_p3  <= in_p2;
    end
end

wire [LGSPAN-1:0] addr_r = cnt[LGSPAN-1:0];       // 读地址 (t)
wire [LGSPAN-1:0] addr_w = cnt_p3[LGSPAN-1:0];    // 写地址 (t-3)
wire              wr_bfpart = cnt_p3[LGSPAN];     // 写操作是否处于后半区

// --- 3. BRAM 例化 (Simple Dual Port) ---
reg  [31:0]           delay_line [0:(1<<LGSPAN)-1];
reg  [(2*CWIDTH-1):0] cmem       [0:(1<<LGSPAN)-1];
initial $readmemh(COEFFILE, cmem);
    // 组合逻辑直接读出 上支路 和 对应的旋转因子
reg  [31:0]           delay_out_p1, delay_out_p2, delay_out_p3;
wire [31:0]           delay_out = delay_line[addr_r];
wire [(2*CWIDTH-1):0] coef_comb = cmem[addr_r];

always @(posedge i_clk) begin
    if (i_ce) begin
        // --- RAM 读取值的移位备份 (为了能在 t+3 时将其输出) ---
        delay_out_p1 <= delay_out;
        delay_out_p2 <= delay_out_p1;
        delay_out_p3 <= delay_out_p2;

        // --- RAM 写入 (执行 t-3 的写入) ---
        // 只有当启动后才允许写入（此时 cnt_p3 才有效）
        if (started) begin
            if (wr_bfpart)
                delay_line[addr_w] <= diff_out;   // 后半区：写回算好的旋转乘积
            else
                delay_line[addr_w] <= in_p3;      // 前半区：写入延迟了 3 拍的输入数据
        end
    end
end

// --- 4. DSP 乘加流水线计算 (P=3) ---
// -------- Stage 1: 加减法 (从 delay_out 和 i_data 到 sum/diff) --------
reg signed [IWIDTH:0] sum_q, sum_i, diff_q, diff_i;
reg [CWIDTH-1:0] coef_i, coef_q;

always @(posedge i_clk) begin
    if (i_ce) begin
        // 这里 delay_out 和 i_data 对齐
        sum_q  <= $signed(delay_out[15:0])  + $signed(i_data[15:0]);
        sum_i  <= $signed(delay_out[31:16]) + $signed(i_data[31:16]);
        diff_q <= $signed(delay_out[15:0])  - $signed(i_data[15:0]);
        diff_i <= $signed(delay_out[31:16]) - $signed(i_data[31:16]);
        coef_i <= coef_comb[2*CWIDTH-1 : CWIDTH];
        coef_q <= coef_comb[CWIDTH-1 : 0];
    end
end

// -------- Stage 2: 乘法打拍开启 MREG --------
reg signed [IWIDTH+CWIDTH:0] prod_qq, prod_ii, prod_qi, prod_iq;
reg [CWIDTH+IWIDTH:0] sum_i_ext, sum_q_ext; // 和支路也要同步等一拍

always @(posedge i_clk) begin
    if (i_ce) begin
        prod_qq <= diff_q * $signed(coef_q);
        prod_ii <= diff_i * $signed(coef_i);
        prod_qi <= diff_q * $signed(coef_i);
        prod_iq <= diff_i * $signed(coef_q);
        
        sum_i_ext <= { {2{sum_i[IWIDTH]}}, sum_i, {(CWIDTH-2){1'b0}} };
        sum_q_ext <= { {2{sum_q[IWIDTH]}}, sum_q, {(CWIDTH-2){1'b0}} };
    end
end
// 标准复乘只需要 38 位的中间级
wire signed [IWIDTH+CWIDTH+1:0] mpy_i = prod_ii - prod_qq; // 位宽 38 位 [37:0]
wire signed [IWIDTH+CWIDTH+1:0] mpy_q = prod_qi + prod_iq;

// -------- Stage 3: 乘加结果交由 convround --------
wire [15:0] sum_out_q, sum_out_i;
wire [15:0] diff_out_q, diff_out_i;

// cv_l* (左分支): 传入 37 位，SHIFT=2，截取范围 (37-1-2) = 34，到 (34-16+1) = 19
convround #(CWIDTH+IWIDTH+1, 16, 2) cv_li(i_clk, i_ce, sum_i_ext, sum_out_i);
convround #(CWIDTH+IWIDTH+1, 16, 2) cv_lq(i_clk, i_ce, sum_q_ext, sum_out_q);

// cv_r* (右分支): mpy_i/q 是 38 位。为了截去同样范围的底端 19 位（也就是切出 [34:19]），
// 用法公式是： MSB = 位宽 - 1 - SHIFT => 34 = 38 - 1 - SHIFT，算出来 SHIFT=3。
// （OpenWifi 的乘积是 39 位，所以它的 SHIFT=4，实际上切出的段一致）
convround #(CWIDTH+IWIDTH+2, 16, 3) cv_ri(i_clk, i_ce, mpy_i, diff_out_i);
convround #(CWIDTH+IWIDTH+2, 16, 3) cv_rq(i_clk, i_ce, mpy_q, diff_out_q);

wire [31:0] sum_out  = {sum_out_i,  sum_out_q};
wire [31:0] diff_out = {diff_out_i, diff_out_q};

// --- 5. 组合输出 ---
// 在 t+3 拍：
// - 如果处于后半区，输出刚才算好的 sum_out 
// - 如果处于前半区，输出从 RAM 中读出并等待了 P 拍的上一帧 diff_out（也就是 delay_out_p3）
assign o_data = wr_bfpart ? sum_out : delay_out_p3;

// --- 6. 同步信号输出 ---
// stage-local sync token, period = 2^(LGSPAN+1) valid cycles
wire      stage_sync_token = started && (cnt == (1 << LGSPAN));
reg [2:0] sync_pipe;
always @(posedge i_clk) begin
    if (i_reset) begin
        sync_pipe <= 3'b000;
    end else if (i_ce) begin
        sync_pipe <= {sync_pipe[1:0], stage_sync_token};
    end
end
assign o_sync = sync_pipe[2];

endmodule
