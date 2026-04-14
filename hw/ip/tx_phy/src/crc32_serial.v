// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026  youholic
//
// Project:     OpenTxWiFi - IEEE 802.11a TX-only PHY for Zynq 7010
// Module:      crc32_serial
// Description: Serial CRC-32 (FCS) generator. Reflected poly 0xEDB88320;
//              output is bit-inverted CRC state per 802.11 FCS convention.

`timescale 1ns / 1ps

module crc32_serial (
    input   wire clk,
    input   wire arest,
    input   wire enable,
    input   wire crc_in,

    output  wire [31:0] crc_out
);

reg    [31:0] crc_state;
wire   feedback;
assign feedback = crc_in ^ crc_state[0]; 
assign crc_out  = ~ crc_state;

//CRC generator polynomial: x^{32} + x^{26} + x^{23} + x^{22} + x^{16} + x^{12} + x^{11} + x^{10} + x^8 + x^7 + x^5 + x^4 + x^2 + x + 1
//LSB-first, reflected polynomial: 0xEDB88320
always @(posedge clk) begin
    if(arest)begin
        crc_state <= 32'hFFFFFFFF;
    end 
    else if(enable) begin
        crc_state[31]    <= feedback;
        crc_state[30:26] <= crc_state[31:27];           // bit30~26: poly=0
        crc_state[25]    <= feedback ^ crc_state[26];   // bit25: poly=1
        crc_state[24]    <= crc_state[25];              // bit24: poly=0
        crc_state[23]    <= feedback ^ crc_state[24];   // bit23: poly=1  
        crc_state[22]    <= feedback ^ crc_state[23];   // bit22: poly=1
        crc_state[21]    <= feedback ^ crc_state[22];   // bit21: poly=1
        crc_state[20:17] <= crc_state[21:18];           // bit20~17: poly=0
        crc_state[16]    <= feedback ^ crc_state[17];   // bit16: poly=1  
        crc_state[15]    <= crc_state[16];              // bit15: poly=0  
        crc_state[14:13] <= crc_state[15:14];           // bit14~13: poly=0
        crc_state[12]    <= feedback ^ crc_state[13];   // bit12: poly=1  
        crc_state[11]    <= feedback ^ crc_state[12];   // bit11: poly=1
        crc_state[10]    <= feedback ^ crc_state[11];   // bit10: poly=1
        crc_state[9]     <= crc_state[10];              // bit9:  poly=0  
        crc_state[8]     <= feedback ^ crc_state[9];    // bit8:  poly=1  
        crc_state[7]     <= feedback ^ crc_state[8];    // bit7:  poly=1
        crc_state[6]     <= crc_state[7];               // bit6:  poly=0  
        crc_state[5]     <= feedback ^ crc_state[6];    // bit5:  poly=1  
        crc_state[4]     <= feedback ^ crc_state[5];    // bit4:  poly=1
        crc_state[3]     <= crc_state[4];               // bit3:  poly=0  
        crc_state[2]     <= feedback ^ crc_state[3];    // bit2:  poly=1  
        crc_state[1]     <= feedback ^ crc_state[2];    // bit1:  poly=1
        crc_state[0]     <= feedback ^ crc_state[1];    // bit0:  poly=1
    end
end    
endmodule