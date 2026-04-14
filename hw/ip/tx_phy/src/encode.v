// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026  youholic
//
// Project:     OpenTxWiFi - IEEE 802.11a TX-only PHY for Zynq 7010
// Module:      encode
// Description: Rate-1/2 BCC convolutional encoder. Polynomials G0=0133,
//              G1=0171 (octal). One bit in, two coded bits out per clock.

`timescale 1ns / 1ps

module encode (
    input  wire clk,
    input  wire arest,
    input  wire enc_en,
    input  wire enc_in,

    output wire [1:0] enc_out
);
    reg [5:0] state;
    always @(posedge clk)
    if (arest) begin
        state <= 0;
    end else if(enc_en) begin
        state <= {state[4:0], enc_in};
    end
    assign enc_out[0] =  enc_in ^ state[0] ^ state[1] ^ state[2] ^ state[5];
    assign enc_out[1] =  enc_in ^ state[1] ^ state[2] ^ state[4] ^ state[5];

endmodule