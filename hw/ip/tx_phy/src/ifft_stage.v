// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026  youholic
//
// Project:     OpenTxWiFi - IEEE 802.11a TX-only PHY for Zynq 7010
// Module:      ifft_stage
// Description: Generic Radix-2 DIF SDF butterfly stage (P=3 pipeline,
//              DSP MREG). Twiddle coefficients from COEFFILE hex memory.
// Reference:   openwifi / Gisselquist ZipCPU FFT

`timescale 1ns / 1ps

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

// --- 2. Pipeline delay registers for P=3 pipeline stages ---
reg [LGSPAN:0] cnt_p1, cnt_p2, cnt_p3;
reg [31:0]     in_p1,  in_p2,  in_p3;
always @(posedge i_clk) begin
    if (i_ce) begin
        cnt_p1 <= cnt;        cnt_p2 <= cnt_p1;     cnt_p3 <= cnt_p2;
        in_p1  <= i_data;     in_p2  <= in_p1;      in_p3  <= in_p2;
    end
end

wire [LGSPAN-1:0] addr_r = cnt[LGSPAN-1:0];       // Read address (at time t)
wire [LGSPAN-1:0] addr_w = cnt_p3[LGSPAN-1:0];    // Write address (at time t-3)
wire              wr_bfpart = cnt_p3[LGSPAN];      // Write phase: butterfly upper half

// --- 3. Delay-line RAM (Simple Dual Port) ---
reg  [31:0]           delay_line [0:(1<<LGSPAN)-1];
reg  [(2*CWIDTH-1):0] cmem       [0:(1<<LGSPAN)-1];
initial $readmemh(COEFFILE, cmem);
    // Combinational read; pipeline registers align with butterfly timing
reg  [31:0]           delay_out_p1, delay_out_p2, delay_out_p3;
wire [31:0]           delay_out = delay_line[addr_r];
wire [(2*CWIDTH-1):0] coef_comb = cmem[addr_r];

always @(posedge i_clk) begin
    if (i_ce) begin
        // --- Pipeline RAM read value by 3 cycles (ready at time t+3) ---
        delay_out_p1 <= delay_out;
        delay_out_p2 <= delay_out_p1;
        delay_out_p3 <= delay_out_p2;

        // --- RAM write (executes the write scheduled at t-3) ---
        // Only write when started so that cnt_p3 is valid
        if (started) begin
            if (wr_bfpart)
                delay_line[addr_w] <= diff_out;   // Upper half: store twiddle-rotated diff
            else
                delay_line[addr_w] <= in_p3;      // Lower half: delay input by 3 cycles
        end
    end
end

// --- 4. DSP butterfly compute pipeline (P=3) ---
// -------- Stage 1: Adder tree (compute sum/diff from delay_out and i_data) --------
reg signed [IWIDTH:0] sum_q, sum_i, diff_q, diff_i;
reg signed [CWIDTH-1:0] coef_i, coef_q;

always @(posedge i_clk) begin
    if (i_ce) begin
        // Latch delay_out and i_data as sum/diff
        sum_q  <= $signed(delay_out[15:0])  + $signed(i_data[15:0]);
        sum_i  <= $signed(delay_out[31:16]) + $signed(i_data[31:16]);
        diff_q <= $signed(delay_out[15:0])  - $signed(i_data[15:0]);
        diff_i <= $signed(delay_out[31:16]) - $signed(i_data[31:16]);
        coef_i <= $signed(coef_comb[2*CWIDTH-1 : CWIDTH]);
        coef_q <= $signed(coef_comb[CWIDTH-1 : 0]);
    end
end

// -------- Stage 2: Complex multiply targeting MREG --------
reg signed [IWIDTH+CWIDTH:0] prod_qq, prod_ii, prod_qi, prod_iq;
reg signed [CWIDTH+IWIDTH:0] sum_i_ext, sum_q_ext; // Sum path also needs one pipeline stage
always @(posedge i_clk) begin
    if (i_ce) begin
        prod_qq <= $signed(diff_q) * $signed(coef_q);
        prod_ii <= $signed(diff_i) * $signed(coef_i);
        prod_qi <= $signed(diff_q) * $signed(coef_i);
        prod_iq <= $signed(diff_i) * $signed(coef_q);
        
        sum_i_ext <= $signed({ {2{sum_i[IWIDTH]}}, sum_i, {(CWIDTH-2){1'b0}} });
        sum_q_ext <= $signed({ {2{sum_q[IWIDTH]}}, sum_q, {(CWIDTH-2){1'b0}} });
    end
end
// Only 38 bits of intermediate product are meaningful
wire signed [IWIDTH+CWIDTH+1:0] mpy_i = prod_ii - prod_qq; // 38-bit result [37:0]
wire signed [IWIDTH+CWIDTH+1:0] mpy_q = prod_qi + prod_iq;

// -------- Stage 3: Post-multiply convround --------
wire [15:0] sum_out_q, sum_out_i;
wire [15:0] diff_out_q, diff_out_i;

// cv_l* (sum path): input is 37-bit, SHIFT=2, MSB of output = (37-1-2)=34, width=16 => trim [34:19]
convround #(CWIDTH+IWIDTH+1, 16, 2) cv_li(i_clk, i_ce, sum_i_ext, sum_out_i);
convround #(CWIDTH+IWIDTH+1, 16, 2) cv_lq(i_clk, i_ce, sum_q_ext, sum_out_q);

// cv_r* (diff/multiply path): mpy_i/q are 38-bit; to match dynamic range, drop lower 19 bits => [34:19]
// MSB = bit_width - 1 - SHIFT => 34 = 38 - 1 - SHIFT, so SHIFT=3
// Note: OpenWifi reference uses 39-bit multiplier with SHIFT=4, which is equivalent
convround #(CWIDTH+IWIDTH+2, 16, 3) cv_ri(i_clk, i_ce, mpy_i, diff_out_i);
convround #(CWIDTH+IWIDTH+2, 16, 3) cv_rq(i_clk, i_ce, mpy_q, diff_out_q);

wire [31:0] sum_out  = {sum_out_i,  sum_out_q};
wire [31:0] diff_out = {diff_out_i, diff_out_q};

// --- 5. Output mux ---
// At time t+3:
//  - Upper half (wr_bfpart=1): output sum_out
//  - Lower half (wr_bfpart=0): output the value read from RAM P cycles ago (delay_out_p3)
assign o_data = wr_bfpart ? sum_out : delay_out_p3;

// --- 6. Sync signal ---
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