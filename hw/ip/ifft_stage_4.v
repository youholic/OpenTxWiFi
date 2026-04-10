module ifft_stage_4 
(
    input  wire        i_clk,
    input  wire        i_reset,
    input  wire        i_ce,
    input  wire        i_sync,
    input  wire [31:0] i_data,
    output wire [31:0] o_data,
    output wire        o_sync
);
    
parameter LGSPAN = 1,
parameter IWIDTH = 16;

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

// --- 2. 基于 P=1 流水线的时序对齐 ---
reg [LGSPAN:0] cnt_p1;
reg [31:0]     in_p1;
always @(posedge i_clk) begin
    if (i_ce) begin
        cnt_p1 <= cnt;
        in_p1  <= i_data;
    end
end

wire [LGSPAN-1:0] addr_r = cnt[LGSPAN-1:0];   
wire [LGSPAN-1:0] addr_w = cnt_p1[LGSPAN-1:0];    
wire              wr_bfpart = cnt_p1[LGSPAN];     

// --- 3. BRAM 例化 (Simple Dual Port) ---
reg  [31:0]           delay_line [0:(1<<LGSPAN)-1];
    // 组合逻辑直接读出 上支路
reg  [31:0]           delay_out_p1;
wire [31:0]           delay_out = delay_line[addr_r];

always @(posedge i_clk) begin
    if (i_ce) begin
        // --- RAM 读取值的移位备份 ---
        delay_out_p1 <= delay_out;

        // --- RAM 写入 ---
        if (started) begin
            if (wr_bfpart)
                delay_line[addr_w] <= diff_out;   // 后半区：写回算好的旋转乘积
            else
                delay_line[addr_w] <= in_p1;      // 前半区：写入延迟了 1 拍的输入数据
        end
    end
end

// --- 4. DSP 乘加流水线计算 (P=1) ---
// -------- Stage 1: 加减法 --------
wire signed [IWIDTH:0] sum_q, sum_i, diff_q, diff_i;

assign    sum_q  = $signed(delay_out[15:0])  + $signed(i_data[15:0]);
assign    sum_i  = $signed(delay_out[31:16]) + $signed(i_data[31:16]);
assign    diff_q = $signed(delay_out[15:0])  - $signed(i_data[15:0]);
assign    diff_i = $signed(delay_out[31:16]) - $signed(i_data[31:16]);

// -------- Stage 2: convround --------
wire signed [15:0] sum_out_q, sum_out_i;
wire signed [15:0] diff_out_q, diff_out_i;

convround #(IWIDTH+1, 16, 0) cv_li(i_clk, i_ce, sum_i, sum_out_i);
convround #(IWIDTH+1, 16, 0) cv_lq(i_clk, i_ce, sum_q, sum_out_q);
convround #(IWIDTH+1, 16, 0) cv_ri(i_clk, i_ce, diff_i, diff_out_i);
convround #(IWIDTH+1, 16, 0) cv_rq(i_clk, i_ce, diff_q, diff_out_q);
// -------- Stage 3: 旋转因子 --------
wire signed [31:0] diff_coe_0, diff_coe_1;
assign diff_coe_0 = { diff_out_i,  diff_out_q};
assign diff_coe_1 = {-diff_out_q,  diff_out_i}; 

wire signed [31:0] sum_out  = {sum_out_i,  sum_out_q};
wire signed [31:0] diff_out = cnt_p1[0] ? diff_coe_1 : diff_coe_0;
// --- 5. 组合输出 ---
assign o_data = wr_bfpart ? sum_out : delay_out_p1;

// --- 6. 同步信号输出 ---
wire stage_sync_token = started && (cnt == (1 << LGSPAN));
reg  sync_pipe;
always @(posedge i_clk) begin
    if (i_reset) begin
        sync_pipe <= 1'b0;
    end else if (i_ce) begin
        sync_pipe <= stage_sync_token;
    end
end
assign o_sync = sync_pipe;

endmodule