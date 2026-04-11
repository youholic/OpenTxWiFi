// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026  youholic
//
// Project:     OpenTxWiFi - IEEE 802.11a TX-only PHY for Zynq 7010
// Module:      ifft_sdf_64
// Description: 64-point Radix-2 DIF SDF IFFT top. Chains ifft_stage_4,
//              two ifft_stage (LGSPAN=4,3), ifft_stage_2, and
//              ifft_bitreverse with convround between stages.
// Reference:   openwifi / Gisselquist ZipCPU FFT

`timescale 1ns / 1ps

module ifft_sdf_64
(
	input  wire i_clk, 
	input  wire i_reset, 
	input  wire i_ce,
	input  wire [31:0] i_data,  
	output reg  o_sync,
	output reg  [31:0] o_data
);

wire sync_64;
wire [31:0] data_64;
ifft_stage	#(.LGSPAN(5), .COEFFILE("icmem_64.mem")) stage_64(
	.i_clk(i_clk), .i_reset(i_reset), .i_ce(i_ce),
	.i_sync(!i_reset), .i_data(i_data), 
	.o_sync(sync_64),  .o_data(data_64)
);

wire sync_32;
wire [31:0] data_32;
ifft_stage	#(.LGSPAN(4), .COEFFILE("icmem_32.mem")) stage_32(
	.i_clk(i_clk), .i_reset(i_reset), .i_ce(i_ce),
	.i_sync(sync_64), .i_data(data_64), 
	.o_sync(sync_32), .o_data(data_32)
);

wire sync_16;
wire [31:0] data_16;
ifft_stage	#(.LGSPAN(3), .COEFFILE("icmem_16.mem")) stage_16(
	.i_clk(i_clk), .i_reset(i_reset), .i_ce(i_ce),
	.i_sync(sync_32), .i_data(data_32), 
	.o_sync(sync_16), .o_data(data_16)
);

wire sync_8;
wire [31:0] data_8;
ifft_stage	#(.LGSPAN(2), .COEFFILE("icmem_8.mem")) stage_8(
	.i_clk(i_clk), .i_reset(i_reset), .i_ce(i_ce),
	.i_sync(sync_16), .i_data(data_16), 
	.o_sync(sync_8),  .o_data(data_8)
);

wire sync_4;
wire [31:0] data_4;
ifft_stage_4 stage_4(
	.i_clk(i_clk), .i_reset(i_reset), .i_ce(i_ce),
	.i_sync(sync_8), .i_data(data_8), 
	.o_sync(sync_4),  .o_data(data_4)
);

wire sync_2;
wire [31:0] data_2;
ifft_stage_2 stage_2(
	.i_clk(i_clk), .i_reset(i_reset), .i_ce(i_ce),
	.i_sync(sync_4), .i_data(data_4), 
	.o_sync(sync_2), .o_data(data_2)
);

wire sync_br;
wire [31:0] data_br;
ifft_bitreverse	stage_1(
	.i_clk(i_clk), .i_reset(i_reset), .i_ce(i_ce), 
	.i_sync(sync_2),  .i_data(data_2), 
	.o_sync(sync_br), .o_data(data_br)
);

//assign o_sync = sync_br;
//assign o_data = data_br;
always @(posedge i_clk) begin
	if(i_reset) begin
		o_sync <= 0;
		o_data <= 32'd0;
	end else begin
		o_sync <= sync_br;
		if(i_ce) begin
			o_data <= data_br;
		end
	end
end

endmodule