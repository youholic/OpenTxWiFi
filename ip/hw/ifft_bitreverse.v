module	ifft_bitreverse(
    input  wire i_clk, 
    input  wire i_reset, 
    input  wire i_ce, 
    input  wire [31:0] i_data, 
    input  wire i_sync,
    output reg  [31:0] o_data, 
    output wire o_sync
    );

reg	[31:0]	brmem [0:127];
reg [6:0]   cnt;

// --- 1. 同步与计数器生成 ---
reg i_sync_reg;
always @(posedge i_clk) begin
    if(i_reset) i_sync_reg <= 1'b0;
    else if(i_ce && i_sync) i_sync_reg <= 1'b1;
end
wire started = i_sync_reg || i_sync;

always @(posedge i_clk) begin
    if (i_reset) cnt <= 0;
    else if (i_ce && started) cnt <= cnt + 1;
end

// --- 2. ram 写入 ---
always @(posedge i_clk) begin
    if(i_ce && started) begin
        brmem [cnt] <= i_data;
    end
end

// --- 2. ram 读出 ---
wire rdstart = (cnt == 63);
reg  rdstart_reg;
wire rdstarted = rdstart || rdstart_reg;
wire [6:0] rdaddr = {~cnt[6],cnt[0],cnt[1],cnt[2],cnt[3],cnt[4],cnt[5]};
always @(posedge i_clk) begin
    if(i_reset) begin
        rdstart_reg <= 0;
    end else begin
        if(i_ce && rdstart) begin
            rdstart_reg <= 1;
        end
    end
end

always @(posedge i_clk) begin
    if(i_reset) begin
        o_data <= 0;
    end else begin
        if(i_ce && rdstarted) begin
            o_data <= brmem [rdaddr];
        end
    end
end

//--- 3. 输出 ---
reg  [1:0] sync_pipe;
always @(posedge i_clk) begin
    if(i_reset) begin
        sync_pipe <= 2'b0;
    end else begin
        if(i_ce) begin
            sync_pipe <= {sync_pipe[0],(cnt[5:0] == 63)};
        end
    end
end
assign o_sync = sync_pipe[1];

endmodule
