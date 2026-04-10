module ifft_stage_2 
(
    input  wire        i_clk,
    input  wire        i_reset,
    input  wire        i_ce,
    input  wire        i_sync,
    input  wire [31:0] i_data,
    output wire [31:0] o_data,
    output wire        o_sync
);

parameter IWIDTH = 16;

reg i_sync_reg;
always @(posedge i_clk) begin
    if(i_reset) i_sync_reg <= 1'b0;
    else if(i_ce && i_sync) i_sync_reg <= 1'b1;
end
wire started = i_sync_reg || i_sync;

reg  cnt;
reg  [31:0] delay_reg;
always @(posedge i_clk) begin
    if (i_reset) cnt <= 0;
    else if (i_ce && started) begin
        cnt <= ~cnt;
        // cnt == 0 时拉入数据 x0
        // cnt == 1 时算出 diff=x0-x1 覆盖写入寄存器，供下一拍输出
        delay_reg <= (!cnt) ? i_data : {diff_i, diff_q};
    end
end
// -------- Stage 1: 加减盲算 --------
// 当 cnt==1 时，delay_reg 里刚好是 x0，i_data 是 x1。盲算有效。
// 当 cnt==0 时，delay_reg 里是上一帧的 diff，盲算结果无效废弃。
wire signed [16:0] sum_i,sum_q,diff_i,diff_q;
assign sum_q  = $signed(delay_reg[15:0])  + $signed(i_data[15:0]);
assign sum_i  = $signed(delay_reg[31:16]) + $signed(i_data[31:16]);
assign diff_q = $signed(delay_reg[15:0])  - $signed(i_data[15:0]);
assign diff_i = $signed(delay_reg[31:16]) - $signed(i_data[31:16]);

// -------- Stage 2: MUX后置与量化 --------
wire signed [16:0] data_i,data_q;
// cnt==1(处于后半区): 直接输出刚算好的 sum
// cnt==0(进入新半区): 延迟线缓存里刚好是上一帧留下的 diff，从寄存器吐出
assign data_i = cnt ? sum_i : $signed(delay_reg[31:16]);
assign data_q = cnt ? sum_q : $signed(delay_reg[15:0]);

wire [15:0] o_data_i, o_data_q;
// OpenWifi laststage 没有旋转因子，因此直接丢 17位 进入 convround(SHIFT=0) 取 [16:1] 除以2
convround #(IWIDTH+1, 16, 0) cv_li(i_clk, i_ce, data_i, o_data_i);
convround #(IWIDTH+1, 16, 0) cv_lq(i_clk, i_ce, data_q, o_data_q);

//-------- output --------
assign o_data = {o_data_i, o_data_q};

// o_sync 控制：laststage的延迟是 1 拍 MUX 加上 1 拍 convround = 2 拍？
// 为了让 sync 跟数据平齐，简单地将上一级的 i_sync 伴随数据拍数穿透即可。
reg [1:0] sync_pipe;
always @(posedge i_clk) begin
    if (i_reset) sync_pipe <= 0;
    else if (i_ce) sync_pipe <= {sync_pipe[0], i_sync};
end
assign o_sync = sync_pipe[1];

endmodule