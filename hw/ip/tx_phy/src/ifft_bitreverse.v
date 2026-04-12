// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026  youholic
//
// Project:     OpenTxWiFi - IEEE 802.11a TX-only PHY for Zynq 7010
// Module:      ifft_bitreverse
// Description: Bit-reversal permutation for 64-point SDF IFFT.
//              128-entry RAM; reads with 6-bit bit-reversed address.
// Reference:   openwifi project (https://github.com/open-sdr/openwifi)

`timescale 1ns / 1ps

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

// --- 1. Startup sync latch ---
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

// --- 2. RAM write path ---
always @(posedge i_clk) begin
    if(i_ce && started) begin
        brmem [cnt] <= i_data;
    end
end

// --- 3. RAM read path (bit-reversed address) ---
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

//--- 4. Sync output ---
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