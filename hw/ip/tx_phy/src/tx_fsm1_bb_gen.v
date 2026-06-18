// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026  youholic
//
// Project:     OpenTxWiFi - IEEE 802.11a TX-only PHY for Zynq 7010
// Module:      tx_fsm1_bb_gen
// Description: FSM1 baseband bit-stream generator. Reads PSDU from BRAM,
//              appends Service field, computes FCS (CRC32 via crc32_serial),
//              scrambles (via scram_serial) and convolutional-encodes
//              (via encode) the bit stream. Outputs encoded bits with
//              AXI-Stream-like backpressure to FSM2 via enc FIFO.
// Reference:   openwifi project (https://github.com/open-sdr/openwifi)
//              IEEE Std 802.11-2020, Section 17 (OFDM PHY)

`timescale 1ns / 1ps

module tx_fsm1_bb_gen (
    input  wire        clk,
    input  wire        arest,

    input  wire        phy_tx_start,
    input  wire [3:0]  mcs,
    input  wire [11:0] psdu_len,
    input  wire [6:0]  data_scram_seed,
    input  wire [63:0] bram_din,
    output reg  [8:0]  bram_addr,

    input  wire        enc_iready,
    output wire        enc_ivalid,
    output wire        enc_ilast,
    output wire [1:0]  enc_idata
);

//////////////////////////////////////////////////////////////////////////
// FSM1: Reads MAC frame, computes FCS, scrambles and encodes bit stream
//////////////////////////////////////////////////////////////////////////
localparam IDLE       = 0;
localparam L_SIG      = 1;
localparam SERVICE    = 2;
localparam PSDU_DATA  = 3;
localparam PSDU_CRC   = 4;
localparam TAIL       = 5;
localparam PAD        = 6;

reg  [2:0] FSM1_curr_state;
reg  [2:0] FSM1_next_state;
reg  [7:0] N_DBPS;
always @(*) begin
    case(mcs)
        4'b1011: begin  N_DBPS = 24;  end  //  6 Mbps
        4'b1111: begin  N_DBPS = 36;  end  //  9 Mbps
        4'b1010: begin  N_DBPS = 48;  end  // 12 Mbps
        4'b1110: begin  N_DBPS = 72;  end  // 18 Mbps
        4'b1001: begin  N_DBPS = 96;  end  // 24 Mbps
        4'b1101: begin  N_DBPS = 144; end  // 36 Mbps
        4'b1000: begin  N_DBPS = 192; end  // 48 Mbps
        4'b1100: begin  N_DBPS = 216; end  // 54 Mbps
        default: begin  N_DBPS = 24;  end  //  6 Mbps
    endcase
end

// State transition (clocked)
always @(posedge clk) begin
    if (arest)
        FSM1_curr_state <= IDLE;
    else if (enc_iready) begin
        FSM1_curr_state <= FSM1_next_state; 
    end
end

always @(*) begin
    FSM1_next_state = FSM1_curr_state; 
    case (FSM1_curr_state)
        IDLE: begin
            if (phy_tx_start) FSM1_next_state = L_SIG;
            else          FSM1_next_state = IDLE;
        end
        L_SIG: begin
            if (plcp_bit_cnt == 5'd23) FSM1_next_state = SERVICE;
            else           FSM1_next_state = L_SIG;
        end
        SERVICE: begin
            if (service_bit_cnt == 4'd15) FSM1_next_state = PSDU_DATA;
            else            FSM1_next_state = SERVICE;
        end
        PSDU_DATA: begin
            if (psdu_bit_cnt == PSDU_BIT_LEN - 33) FSM1_next_state = PSDU_CRC;
            else            FSM1_next_state = PSDU_DATA;
        end
        PSDU_CRC: begin
            if (psdu_bit_cnt == PSDU_BIT_LEN - 1) FSM1_next_state = TAIL;
            else            FSM1_next_state = PSDU_CRC;
        end
        TAIL: begin
            if (tail_bit_cnt == 3'd5) FSM1_next_state = PAD;
            else            FSM1_next_state = TAIL;
        end
        PAD: begin
            if (dbps_bit_cnt == N_DBPS - 1) FSM1_next_state = IDLE;
            else            FSM1_next_state = PAD;
        end
        default: FSM1_next_state = IDLE;
    endcase
end

// FSM1 bit counters
reg  [4:0]  plcp_bit_cnt;
reg  [3:0]  service_bit_cnt;
reg  [4:0]  crc_bit_cnt;
reg  [2:0]  tail_bit_cnt;
reg  [14:0] psdu_bit_cnt;
reg  [7:0]  dbps_bit_cnt;
// FSM1 frame length registers
reg         last_bit;       // Last bit latch (boundary buffer)
wire [23:0] l_sig_data = {6'b0,parity,psdu_len,1'b0,mcs};
wire [14:0] PSDU_BIT_LEN = {psdu_len, 3'd0};   // PSDU total bit length
wire parity = ^{mcs,psdu_len};

always @(posedge clk) begin
    if (arest) begin
        bram_addr <= 0;
        plcp_bit_cnt <= 5'd0;
        service_bit_cnt <= 4'd0;
        crc_bit_cnt  <= 5'b0;
        tail_bit_cnt <= 3'b0;
        psdu_bit_cnt <= 15'd0;
        dbps_bit_cnt <= 8'd0;
    end
    else if(enc_iready) begin
        case (FSM1_curr_state)
            IDLE: begin
                if (phy_tx_start) begin
                    plcp_bit_cnt    <= 5'd0;
                    service_bit_cnt <= 4'd0;
                    crc_bit_cnt     <= 5'd0;
                    tail_bit_cnt    <= 3'b0;
                    psdu_bit_cnt    <= 15'd0;
                    bram_addr       <= 9'd0;
                end
            end
            L_SIG: begin
                plcp_bit_cnt <= plcp_bit_cnt + 1'b1;
            end
            SERVICE: begin
                service_bit_cnt <= service_bit_cnt + 1'b1;
            end
            PSDU_DATA: begin
                psdu_bit_cnt <= psdu_bit_cnt + 1'b1;
                if(psdu_bit_cnt[5:0] == 62) begin 
                    last_bit  <= bram_din[63];
                    bram_addr <= bram_addr + 1;
                end
            end
            PSDU_CRC: begin
                psdu_bit_cnt <= psdu_bit_cnt + 1'b1;
                crc_bit_cnt  <= crc_bit_cnt + 1'b1;
            end
            TAIL: begin
                tail_bit_cnt <= tail_bit_cnt + 1'b1;
            end
            PAD: begin
            end
            default: begin
                plcp_bit_cnt <= 5'd0;
                service_bit_cnt <= 4'd0;
                psdu_bit_cnt <= 15'd0;
                crc_bit_cnt  <= 5'd0;
                tail_bit_cnt <= 3'd0;
            end
        endcase

        if(FSM1_curr_state <= PAD && FSM1_curr_state >= SERVICE) begin
            if(dbps_bit_cnt == N_DBPS - 1) begin
                dbps_bit_cnt <= 8'd0;
            end else
                dbps_bit_cnt <= dbps_bit_cnt + 1'b1;
        end 
    end
end

//////////////////////////////////////////////////////////////////////////
// FCS (CRC32)
//////////////////////////////////////////////////////////////////////////
wire crc_in;
wire crc_en;
wire [31:0] fcs_data;

assign crc_in = (FSM1_curr_state == PSDU_DATA)? (psdu_bit_cnt[5:0] == 6'd63 ? last_bit : bram_din[psdu_bit_cnt[5:0]]): 1'b0;
assign crc_en =  FSM1_curr_state == PSDU_DATA && enc_iready;

crc32_serial fcs_inst(
    .clk(clk),
    .arest(arest),
    .enable(crc_en),
    .crc_in(crc_in),
    .crc_out(fcs_data)
);

//////////////////////////////////////////////////////////////////////////
// Scrambler
//////////////////////////////////////////////////////////////////////////
reg scram_in;
wire scram_en;
wire scram_data;
wire scram_arest = arest | (FSM1_curr_state == IDLE && phy_tx_start);

assign scram_en = (FSM1_curr_state >= SERVICE) && (FSM1_curr_state <= PAD) && (FSM1_curr_state != TAIL) && enc_iready;
always @(*) begin
    case (FSM1_curr_state)
        PSDU_DATA:  scram_in = (psdu_bit_cnt[5:0] == 6'd63) ? last_bit : bram_din[psdu_bit_cnt[5:0]];
        PSDU_CRC:   scram_in = fcs_data[crc_bit_cnt];
        default:    scram_in = 0;
    endcase
end

scram_serial scram_inst(
    .clk(clk),
    .arest(scram_arest),
    .enable(scram_en),
    .scram_in(scram_in),
    .init_scram_state(data_scram_seed),

    .scram_out(scram_data)
);

//////////////////////////////////////////////////////////////////////////
// BCC Encoder
//////////////////////////////////////////////////////////////////////////
wire enc_en;
wire enc_in;
wire enc_rst;
wire [1:0] enc_data;

assign enc_rst = arest | (FSM1_curr_state == IDLE) | ((plcp_bit_cnt == 23) && enc_iready);
assign enc_en  = (FSM1_curr_state >= L_SIG) && (FSM1_curr_state <= PAD) && enc_iready;
assign enc_in  = (FSM1_curr_state == L_SIG) ? l_sig_data[plcp_bit_cnt] : ((FSM1_curr_state == TAIL) ? 1'b0 : scram_data);
encode encode_inst(
    .clk(clk),
    .arest(enc_rst),
    .enc_en(enc_en),
    .enc_in(enc_in),

    .enc_out(enc_data)
);

//////////////////////////////////////////////////////////////////////////
// FIFO output: FSM1 -> FSM2 backpressure interface
//////////////////////////////////////////////////////////////////////////
assign enc_idata  = enc_data;
assign enc_ivalid = (FSM1_curr_state >= L_SIG) && (FSM1_curr_state <= PAD);
assign enc_ilast  = (FSM1_curr_state == PAD) && (dbps_bit_cnt == N_DBPS - 1) && enc_ivalid;

endmodule