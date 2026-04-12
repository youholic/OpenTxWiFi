// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026  youholic
//
// Project:     OpenTxWiFi - IEEE 802.11a TX-only PHY for Zynq 7010
// Module:      tx_fsm3_rf_out
// Description: FSM3 RF output sequencer. Sequences L-STF (160 samples),
//              L-LTF (160 samples), then per-symbol CP (16 samples from
//              CP FIFO) + OFDM data (64 samples from PKT FIFO).
// Reference:   openwifi project (https://github.com/open-sdr/openwifi)
//              IEEE Std 802.11-2020, Section 17 (OFDM PHY)

`timescale 1ns / 1ps

module tx_fsm3_rf_out (
    input   wire        clk,
    input   wire        arest,
    input   wire        phy_tx_start,
    output  reg         phy_tx_done,

    input   wire        cp_ovalid,
    input   wire [31:0] cp_odata,
    output  reg         cp_oready,

    input   wire        pkt_ovalid,
    input   wire [31:0] pkt_odata,
    input   wire        pkt_olast,
    output  reg         pkt_oready,

    input  wire         tx_iq_iready,
    output reg          tx_iq_ivalid,
    output reg   [31:0] tx_iq_idata
);

//////////////////////////////////////////////////////////////////////////
// FSM3: Preamble and cyclic prefix concatenation output
//////////////////////////////////////////////////////////////////////////
localparam IDLE      = 0;
localparam L_STF     = 1;
localparam L_LTF     = 2;
localparam CP_DATA   = 3;
localparam PKT_DATA  = 4;

reg  [2:0] FSM3_curr_state;
reg  [2:0] FSM3_next_state;

always @(posedge clk) begin
    if(arest) begin
        FSM3_curr_state <= IDLE;
    end else begin
        FSM3_curr_state <= FSM3_next_state;
    end
end

always @(*) begin
    FSM3_next_state = FSM3_curr_state;
    case (FSM3_curr_state)
        IDLE:begin
            if(phy_tx_start && tx_iq_iready) FSM3_next_state = L_STF;
            else             FSM3_next_state = IDLE;
        end
        L_STF:begin
            if(tx_iq_cnt == 159 && tx_iq_iready) FSM3_next_state = L_LTF;
            else             FSM3_next_state = L_STF;
        end
        L_LTF:begin
            if(tx_iq_cnt == 159 && tx_iq_iready) FSM3_next_state = CP_DATA;
            else             FSM3_next_state = L_LTF;
        end
        CP_DATA:begin
            if(tx_iq_cnt [3:0] == 15 && tx_iq_iready && cp_ovalid) FSM3_next_state = PKT_DATA;
            else             FSM3_next_state = CP_DATA;
        end
        PKT_DATA:begin
            if(tx_iq_cnt [5:0] == 63 && tx_iq_iready && pkt_ovalid) begin
                if(pkt_olast) begin
                    FSM3_next_state = IDLE;
                end else begin
                    FSM3_next_state = CP_DATA; 
                end
            end else    
                FSM3_next_state = PKT_DATA;
        end
        default: FSM3_next_state = IDLE;
    endcase
end

reg  [7:0] tx_iq_cnt;
always @(posedge clk) begin
    if(arest) begin
        tx_iq_cnt   <= 0;
        phy_tx_done <= 0;
    end else if(tx_iq_iready) begin
        case (FSM3_curr_state)
            IDLE:begin
                if(phy_tx_start) begin
                    tx_iq_cnt <= 0;
                    phy_tx_done <= 0;
                end
            end
            L_STF:begin
                if(tx_iq_cnt < 159) begin
                    tx_iq_cnt <= tx_iq_cnt + 1;
                end else begin
                    tx_iq_cnt <= 0;
                end
            end
            L_LTF:begin
                if(tx_iq_cnt < 159) begin
                    tx_iq_cnt <= tx_iq_cnt + 1;
                end else begin
                    tx_iq_cnt <= 0;
                end
            end
            CP_DATA:begin
                if(cp_ovalid) begin
                    if(tx_iq_cnt [3:0] < 15) begin
                        tx_iq_cnt <= tx_iq_cnt + 1;
                    end else begin
                        tx_iq_cnt  <= 0;
                    end
                end
            end
            PKT_DATA:begin
                if(pkt_ovalid) begin
                    if(tx_iq_cnt [5:0] < 63) begin
                        tx_iq_cnt <= tx_iq_cnt + 1;
                    end else begin
                        tx_iq_cnt <= 0;
                        if(pkt_olast) begin
                            phy_tx_done <= 1;
                        end
                    end
                end
            end
            default:tx_iq_cnt <= 0;
        endcase
    end
end

//////////////////////////////////////////////////////////////////////////
// L_STF ROM
//////////////////////////////////////////////////////////////////////////
wire [31:0] l_stf;
l_stf_rom l_stf_rom (
    .addr(tx_iq_cnt[3:0]),
    .dout(l_stf)
);
//////////////////////////////////////////////////////////////////////////
// L_LTF ROM
//////////////////////////////////////////////////////////////////////////
wire [31:0] l_ltf;
l_ltf_rom l_ltf_rom (
    .addr(tx_iq_cnt[5:0]),
    .dout(l_ltf)
);
//////////////////////////////////////////////////////////////////////////
// output
//////////////////////////////////////////////////////////////////////////
always @(*) begin
    case (FSM3_curr_state)
        L_STF: begin
            tx_iq_idata  = l_stf;
            tx_iq_ivalid = 1;
            cp_oready   = 0;
            pkt_oready  = 0;
        end
        L_LTF: begin
            tx_iq_idata  = l_ltf;
            tx_iq_ivalid = 1;
            cp_oready   = 0;
            pkt_oready  = 0;
        end
        CP_DATA: begin
            tx_iq_idata  = cp_odata;
            tx_iq_ivalid = cp_ovalid;
            cp_oready   = tx_iq_iready;
            pkt_oready  = 0;
        end
        PKT_DATA: begin
            tx_iq_idata  = pkt_odata;
            tx_iq_ivalid = pkt_ovalid;
            cp_oready   = 0;
            pkt_oready  = tx_iq_iready;
        end
        default: begin
            tx_iq_idata  = 0;
            tx_iq_ivalid = 0;
            cp_oready   = 0;
            pkt_oready  = 0;
        end
    endcase
end

endmodule