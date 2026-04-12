// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026  youholic
//
// Project:     OpenTxWiFi - IEEE 802.11a TX-only PHY for Zynq 7010
// Module:      ifft_stage_4
// Description: 4-point SDF butterfly (P=1). Trivial twiddle W4={1,-j}
//              implemented as combinational rotation. 2-entry delay RAM.
// Reference:   openwifi / Gisselquist ZipCPU FFT

`timescale 1ns / 1ps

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
    
parameter LGSPAN = 1;
parameter IWIDTH = 16;

// --- 1. Startup sync latch ---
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

// --- 2. Pipeline delay registers for P=1 pipeline stage ---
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

// --- 3. Delay-line RAM (Simple Dual Port) ---
reg  [31:0]           delay_line [0:(1<<LGSPAN)-1];
    // Combinational read; pipeline register aligns with butterfly timing
reg  [31:0]           delay_out_p1;
wire [31:0]           delay_out = delay_line[addr_r];

always @(posedge i_clk) begin
    if (i_ce) begin
        // --- Pipeline RAM read value by 1 cycle ---
        delay_out_p1 <= delay_out;

        // --- RAM write ---
        if (started) begin
            if (wr_bfpart)
                delay_line[addr_w] <= diff_out;   // Upper half: store twiddle-rotated diff
            else
                delay_line[addr_w] <= in_p1;      // Lower half: delay input by 1 cycle
        end
    end
end

// --- 4. DSP butterfly compute pipeline (P=1) ---
// -------- Stage 1: Combinational adder --------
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
// -------- Stage 3: Twiddle rotation (W4 = {1, -j}) --------
wire signed [31:0] diff_coe_0, diff_coe_1;
assign diff_coe_0 = $signed({ diff_out_i,  diff_out_q});
assign diff_coe_1 = $signed({-diff_out_q,  diff_out_i}); 

wire signed [31:0] sum_out  = {sum_out_i,  sum_out_q};
wire signed [31:0] diff_out = cnt_p1[0] ? diff_coe_1 : diff_coe_0;
// --- 5. Output mux ---
assign o_data = wr_bfpart ? sum_out : delay_out_p1;

// --- 6. Sync signal ---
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