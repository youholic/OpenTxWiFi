// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026  youholic
//
// Project:     OpenTxWiFi - IEEE 802.11a TX-only PHY for Zynq 7010
// Module:      ifft_stage_2
// Description: 2-point last-stage SDF butterfly. No twiddle (W2=1).
//              convround(SHIFT=0) divides by 2 for dynamic range.
// Reference:   openwifi / Gisselquist ZipCPU FFT

`timescale 1ns / 1ps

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
reg  [33:0] delay_reg;
always @(posedge i_clk) begin
    if (i_reset) cnt <= 0;
    else if (i_ce && started) begin
        cnt <= ~cnt;
        // cnt == 0: latch x0 into delay_reg
        // cnt == 1: latch diff = x0 - x1 for the next cycle
        delay_reg <= (!cnt) ? {2'b0, i_data} : {diff_i, diff_q};
    end
end
// -------- Stage 1: Combinational butterfly adder --------
// When cnt==1: delay_reg holds x0, i_data is x1 -> butterfly is valid
// When cnt==0: delay_reg holds previous diff -> butterfly is valid
wire signed [16:0] sum_i,sum_q,diff_i,diff_q;
assign sum_q  = $signed(delay_reg[15:0])  + $signed(i_data[15:0]);
assign sum_i  = $signed(delay_reg[31:16]) + $signed(i_data[31:16]);
assign diff_q = $signed(delay_reg[15:0])  - $signed(i_data[15:0]);
assign diff_i = $signed(delay_reg[31:16]) - $signed(i_data[31:16]);


// -------- Stage 2: Output MUX --------
wire signed [16:0] data_i,data_q;
// cnt==1 (upper half): use sum directly
// cnt==0 (lower half): use diff latched from delay_reg in previous cycle
assign data_i = cnt ? sum_i : (delay_reg[33:17]);
assign data_q = cnt ? sum_q : (delay_reg[16:0]);

wire [15:0] o_data_i, o_data_q;
// OpenWifi last stage has no twiddle rotation; pass 17-bit value through
// convround(SHIFT=0) extracts [16:1], i.e. divides by 2
convround #(IWIDTH+1, 16, 1) cv_li(i_clk, i_ce, data_i, o_data_i);
convround #(IWIDTH+1, 16, 1) cv_lq(i_clk, i_ce, data_q, o_data_q);

//-------- output --------
assign o_data = {o_data_i, o_data_q};

// o_sync timing: last stage has 1-cycle MUX delay + 1-cycle convround = 2 cycles total
// To align sync output, simply delay i_sync by 2 cycles
reg [1:0] sync_pipe;
always @(posedge i_clk) begin
    if (i_reset) sync_pipe <= 0;
    else if (i_ce) sync_pipe <= {sync_pipe[0], i_sync};
end
assign o_sync = sync_pipe[1];

endmodule