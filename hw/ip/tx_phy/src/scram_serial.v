// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026  youholic
//
// Project:     OpenTxWiFi - IEEE 802.11a TX-only PHY for Zynq 7010
// Module:      scram_serial
// Description: Serial scrambler using a 7-bit LFSR (poly x^7+x^4+1,
//              IEEE 802.11). Seed from init_scram_state at reset.

`timescale 1ns / 1ps

module scram_serial (
    input  wire clk,
    input  wire arest,
    input  wire enable,
    input  wire scram_in,
    input  wire [6:0] init_scram_state,

    output wire scram_out
);

    reg [6:0] scram_state;
    assign scram_out = scram_state[3] ^ scram_state[6] ^ scram_in;

    always @(posedge clk) begin
        if(arest)begin
            scram_state <= init_scram_state; 
        end
        else begin
            if(enable)begin
                scram_state <= {scram_state[5:0], (scram_state[3] ^ scram_state[6])};
            end
        end
    end
endmodule