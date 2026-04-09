`timescale 1ns / 1ps

module tx_fsm2_mod_ifft (
    input   wire        clk,
    input   wire        arest,

    input   wire [3:0]  mcs,

    input   wire        enc_ovalid,
    input   wire [1:0]  enc_odata,
    input   wire        enc_olast,
    output  wire        enc_oready,

    input   wire [7:0]  pkt_space,
    input   wire        pkt_iready,
    output  wire        pkt_ivalid,
    output  wire        pkt_ilast,

    input   wire [5:0]  cp_space,
    input   wire        cp_iready,
    output  wire        cp_ivalid,
    output  wire [31:0] pkt_cp_idata

);

//////////////////////////////////////////////////////////////////////////
// FSM2: 打孔交织，星座映射与IFFT变换
//////////////////////////////////////////////////////////////////////////
localparam PUNC_INTERLV   = 0;
localparam PILOT_DC_SB    = 1;
localparam MOD_IFFT_INPUT = 2;
localparam RESET          = 3;

reg  [1:0] FSM2_curr_state;
reg  [1:0] FSM2_next_state;
reg  [7:0] N_DBPS; // 每个OFDM符号承载的数据比特数
reg  [2:0] N_BPSC; // 每个子载波承载的编码比特数
wire [7:0] dbps_size = ofdm_cnt > 0 ? N_DBPS : 24;        // 一个OFDM符号的数据比特数
wire ofdm_puc_done = (dbps_cnt == dbps_size - 1);         // 一个OFDM符号打孔完成
wire dbps_puc_done = (enc_pos == 1) || (|punc_info == 1); // 一个数据比特完成打孔

always @(*) begin
    case(mcs)
        4'b1011: begin  N_BPSC = 1;  N_DBPS = 24;   end  //  6 Mbps
        4'b1111: begin  N_BPSC = 1;  N_DBPS = 36;   end  //  9 Mbps
        4'b1010: begin  N_BPSC = 2;  N_DBPS = 48;   end  // 12 Mbps
        4'b1110: begin  N_BPSC = 2;  N_DBPS = 72;   end  // 18 Mbps
        4'b1001: begin  N_BPSC = 4;  N_DBPS = 96;   end  // 24 Mbps
        4'b1101: begin  N_BPSC = 4;  N_DBPS = 144;  end  // 36 Mbps
        4'b1000: begin  N_BPSC = 6;  N_DBPS = 192;  end  // 48 Mbps
        4'b1100: begin  N_BPSC = 6;  N_DBPS = 216;  end  // 54 Mbps
        default: begin  N_BPSC = 1;  N_DBPS = 24;   end  //  6 Mbps
    endcase
end
// 状态转移
always @(posedge clk) begin
    if (arest)
        FSM2_curr_state <= PUNC_INTERLV;
    else
        FSM2_curr_state <= FSM2_next_state;
end

always @(*) begin
    FSM2_next_state = FSM2_curr_state; 
    case (FSM2_curr_state)
        PUNC_INTERLV:begin
            if (ofdm_puc_done && dbps_puc_done) FSM2_next_state = PILOT_DC_SB;
            else          FSM2_next_state = PUNC_INTERLV;
        end
        PILOT_DC_SB:begin
            FSM2_next_state = MOD_IFFT_INPUT;
        end
        MOD_IFFT_INPUT:begin
            if (iq_cnt == 63) FSM2_next_state = RESET;
            else          FSM2_next_state = MOD_IFFT_INPUT;
        end
        RESET: begin 
            if (enc_olast_reg) FSM2_next_state = RESET;
            else          FSM2_next_state = PUNC_INTERLV;
        end
        default: FSM2_next_state = PUNC_INTERLV;
    endcase
end

// FSM2 计数寄存器
reg  [10:0] ofdm_cnt;
reg  [7:0]  dbps_cnt;
reg  [5:0]  iq_cnt;
// FSM2 输出寄存器
reg  enc_olast_reg;
reg  enc_pos;
reg  ifft_ce;
reg  [5:0]  mod_addr;
reg  [31:0] pilot_iq [3:0];
reg  [6:0]  pilot_scram_state;

always @(posedge clk) begin
    if (arest) begin
        ofdm_cnt <= 0;
        dbps_cnt <= 0;
        iq_cnt   <= 0;

        enc_olast_reg <= 0;
        enc_pos  <= 0;
        ifft_ce  <= 0;
        mod_addr <= 0;
        pilot_scram_state <= 7'b1111111;
    end
    else begin
        case (FSM2_curr_state)
            PUNC_INTERLV: begin
                if(enc_olast) begin
                    enc_olast_reg <= 1;
                end
                if(pkt_space > 63 && cp_space > 15 && enc_ovalid == 1) begin
                    // 未打孔时，编码位置自动翻转
                    if(|punc_info == 0)
                        enc_pos <= ~enc_pos;
                    // 编码比特在第二位或编码比特被打孔    
                    if(dbps_puc_done) begin
                        if(ofdm_puc_done) begin
                            dbps_cnt <= 0;
                        end else begin
                            dbps_cnt <= dbps_cnt + 1;
                        end
                    end
                end
            end
            PILOT_DC_SB:begin
                if(pilot_gain == 0) begin
                    pilot_iq[0] <= {16'h4000, 16'h0000};
                    pilot_iq[1] <= {16'h4000, 16'h0000};
                    pilot_iq[2] <= {16'h4000, 16'h0000};
                    pilot_iq[3] <= {16'hC000, 16'h0000};
                end else begin
                    pilot_iq[0] <= {16'hC000, 16'h0000};
                    pilot_iq[1] <= {16'hC000, 16'h0000};
                    pilot_iq[2] <= {16'hC000, 16'h0000};
                    pilot_iq[3] <= {16'h4000, 16'h0000};
                end
                pilot_scram_state <= {pilot_scram_state[5:0], (pilot_scram_state[3] ^ pilot_scram_state[6])};
                iq_cnt <= 0;
                ifft_ce <= 1;
            end
            MOD_IFFT_INPUT:begin
                if(iq_cnt < 63) begin
                    iq_cnt <= iq_cnt + 1;
                    // ram中前24组是负子载波，后24组是正子载波
                    if(iq_cnt < 6)
                        mod_addr <= iq_cnt[5:0] + 24;
                    else if(iq_cnt < 20)
                        mod_addr <= iq_cnt[5:0] + 23;
                    else if(iq_cnt < 28)
                        mod_addr <= iq_cnt[5:0] + 22;
                    else if(iq_cnt < 42)
                        mod_addr <= iq_cnt[5:0] - 37;
                    else if(iq_cnt < 56)
                        mod_addr <= iq_cnt[5:0] - 38;
                    else if(iq_cnt < 63)
                        mod_addr <= iq_cnt[5:0] - 39;
                end else begin
                    ifft_ce <= 0;
                    ofdm_cnt <= ofdm_cnt + 1;
                end
            end
            RESET: begin
                if(enc_olast_reg && pkt_space > 2 && cp_space > 2) 
                    ifft_ce <= 1;
                else
                    ifft_ce <= 0;
            end
            default: begin
            end
        endcase
    end
end

//////////////////////////////////////////////////////////////////////////
// FIFO：对 编码 -> 打孔 路径进行解耦与反压
//////////////////////////////////////////////////////////////////////////
assign enc_oready = (FSM2_curr_state == PUNC_INTERLV && enc_ovalid == 1 && dbps_puc_done && pkt_space > 63 && cp_space > 15);

//////////////////////////////////////////////////////////////////////////
// 打孔交织 puncturing & interleaving
//////////////////////////////////////////////////////////////////////////
// 打孔 & 交织索引查找表
wire [1:0]  punc_info;
wire [17:0] interlv_addrs;
punc_interlv_lut punc_interlv_lut(
    .rate(ofdm_cnt > 0 ? mcs : 4'b1011),
    .idx_i(dbps_cnt),
    .idx_o(interlv_addrs),
    .punc_o(punc_info)
);
//打孔 & 交织缓存
wire       bits_ram_en;
wire       punc_bit;
wire [8:0] bits_ram_waddr;
wire [5:0] bits_to_mod;
ram_simo #(.DEPTH(48)) bits_ram(
    .clk(clk),
    .waddr(bits_ram_waddr),
    .raddr(mod_addr),
    .wen(bits_ram_en),
    .data_i(punc_bit),
    .data_o(bits_to_mod)
);
assign bits_ram_waddr = enc_pos == 1 ? interlv_addrs[17:9] : (punc_info[0] == 0 ? interlv_addrs[8:0] : interlv_addrs[17:9]);
assign bits_ram_en = (FSM2_curr_state == PUNC_INTERLV);
assign punc_bit = enc_pos == 1 ? enc_odata[0] : (punc_info[0] == 0 ? enc_odata[1] : enc_odata[0]);

//////////////////////////////////////////////////////////////////////////
// 星座映射 BPSK, QPSK, 16-QAM and 64-QAM
//////////////////////////////////////////////////////////////////////////
wire [31:0] mod_IQ;
modulation modulation(
    .N_BPSC((ofdm_cnt > 0 ? N_BPSC : 3'd1)),
    .bits_in(bits_to_mod),
    .IQ(mod_IQ)
);

//////////////////////////////////////////////////////////////////////////
// 导频，DC，NULL插入 子载波拼接
//////////////////////////////////////////////////////////////////////////
wire pilot_gain = pilot_scram_state[6] ^ pilot_scram_state[3] ^ 0;
wire [31:0] DC_SB_IQ = {16'h0000, 16'h0000};
reg  [31:0] ifft_iq;
always @* begin
    ifft_iq = 0;
    if(FSM2_curr_state == MOD_IFFT_INPUT) begin
        if(iq_cnt == 0 || (iq_cnt >= 27 && iq_cnt < 38)) begin
            ifft_iq = DC_SB_IQ;
        end else if(iq_cnt == 7) begin
            ifft_iq = pilot_iq[2];
        end else if(iq_cnt == 21) begin
            ifft_iq = pilot_iq[3];
        end else if(iq_cnt == 43) begin
            ifft_iq = pilot_iq[0];
        end else if(iq_cnt == 57) begin
            ifft_iq = pilot_iq[1];
        end else if(iq_cnt < 64) begin
            ifft_iq = mod_IQ;
        end
    end
end

//////////////////////////////////////////////////////////////////////////
// 64点IFFT
//////////////////////////////////////////////////////////////////////////
wire        ifft_o_sync;
wire [31:0] ifft_o_data;
ifft64_sdf ifft64(
    .i_clk(clk), 
    .i_reset(arest),
    .i_ce(ifft_ce),
    .i_data(ifft_iq),
    .o_data(ifft_o_data),
    .o_sync(ifft_o_sync)
);

//////////////////////////////////////////////////////////////////////////
// IFFT 输出计数与 Last 信号延迟追踪
//////////////////////////////////////////////////////////////////////////
reg        ifft_status;
reg        ifft_ce_reg;
reg [31:0] ifft_o_data_reg;
reg [5:0]  ifft_o_iq_cnt;        // 当前输出符号内的样点计数 (0-63)
reg [10:0] ifft_o_sync_cnt;      // 吐出的 OFDM 符号计数
reg [10:0] last_sym_idx;         // 记下哪个符号是最后一个
reg        last_sym_captured;    // 是否已经捕获到了最后一个符号的号牌

always @(posedge clk) begin
    if (arest) begin
        ifft_status <= 0;
        ifft_o_iq_cnt <= 0;
        ifft_o_sync_cnt <= 0;
        last_sym_idx <= 11'h7FF;
        last_sym_captured <= 0;
    end else begin
        ifft_o_data_reg <= ifft_o_data;
        ifft_ce_reg <= ifft_ce;
        
        // 当得知是最后一个符号时，将当前的符号号牌记录下来
        if (enc_olast_reg && !last_sym_captured) begin
            last_sym_idx <= ofdm_cnt;
            last_sym_captured <= 1;
        end

        // 输出端追踪
        if (ifft_o_sync) begin
            ifft_status <= 1;
            ifft_o_sync_cnt <= ifft_o_sync_cnt + 1;
        end

        // 符号内样点计数 (0-63)
        if (ifft_status && ifft_ce) begin
            ifft_o_iq_cnt <= ifft_o_iq_cnt + 1;
        end
    end
end

//////////////////////////////////////////////////////////////////////////
// PKT_FIFO
//////////////////////////////////////////////////////////////////////////
assign pkt_cp_idata  = ifft_o_data_reg;
// PKT FIFO：存储整个 64 样点的 OFDM 符号
assign pkt_ivalid = ifft_ce_reg && ifft_status; 
// 核心解耦：当吐出的符号号牌追上了最后标记的号牌，且刚好是 63 样点时，声明结束
assign pkt_ilast  = (ifft_o_sync_cnt - 1 == last_sym_idx) && (ifft_o_iq_cnt == 63) && pkt_ivalid; 

//////////////////////////////////////////////////////////////////////////
// CP_FIFO
//////////////////////////////////////////////////////////////////////////
// CP FIFO：仅截取 OFDM 符号末尾的 16 个样点 (48-63)
assign cp_ivalid  = ifft_ce_reg && ifft_status && (ifft_o_iq_cnt >= 48);

endmodule