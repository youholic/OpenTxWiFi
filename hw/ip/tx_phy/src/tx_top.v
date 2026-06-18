// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026  youholic
//
// Project:     OpenTxWiFi - IEEE 802.11a TX-only PHY for Zynq 7010
// Module:      tx_top
// Description: Top-level TX PHY wrapper. Instantiates FSM1/2/3 and three
//              AXI-Stream FIFOs (enc, pkt, cp) for inter-stage decoupling.
// Reference:   openwifi project (https://github.com/open-sdr/openwifi)
//              IEEE Std 802.11-2020, Section 17 (OFDM PHY)

`timescale 1ns / 1ps

module tx_top (
    input  wire        clk,
    input  wire        phy_tx_arest,

    input  wire        phy_tx_start,
    output wire        phy_tx_done,

    input  wire [3:0]  mcs,
    input  wire [11:0] psdu_len,
    input  wire [6:0]  data_scram_seed,
    input  wire [63:0] bram_din,
    output wire [8:0]  bram_addr,

    input  wire tx_iq_iready,
    output wire tx_iq_ivalid,
    output wire [31:0] tx_iq_idata
);

wire [1:0] enc_idata;
wire enc_ivalid;
wire enc_iready;
wire enc_ilast;

wire [1:0] enc_odata;
wire enc_ovalid;
wire enc_oready;
wire enc_olast;

wire [31:0] pkt_cp_idata;
wire pkt_ivalid;
wire pkt_iready;
wire pkt_ilast;
wire cp_ivalid;
wire cp_iready;

wire [31:0] pkt_odata;
wire pkt_ovalid;
wire pkt_oready;
wire pkt_olast;

wire [31:0] cp_odata;
wire cp_ovalid;
wire cp_oready;

wire [7:0] pkt_space;
wire [5:0] cp_space;

wire arest;
wire phy_tx_start_int;
wire phy_tx_start_req;
wire phy_tx_start_accept;
wire [3:0] mcs_cfg;
wire [11:0] psdu_len_cfg;
wire [6:0] data_scram_seed_cfg;

reg phy_tx_start_d;
reg phy_tx_busy;
reg phy_tx_pending;
reg [3:0] mcs_reg;
reg [11:0] psdu_len_reg;
reg [6:0] data_scram_seed_reg;

assign arest = phy_tx_arest | phy_tx_done;
assign phy_tx_start_req = phy_tx_start & ~phy_tx_start_d;
assign phy_tx_start_accept = phy_tx_pending & enc_iready & tx_iq_iready;
assign phy_tx_start_int = phy_tx_start_accept;
assign mcs_cfg = mcs_reg;
assign psdu_len_cfg = psdu_len_reg;
assign data_scram_seed_cfg = data_scram_seed_reg;

// Accept one external start request, freeze the frame descriptor, then hold it
// pending until both FSM1 and FSM3 can consume the same internal start event.
always @(posedge clk) begin
    if (phy_tx_arest) begin
        phy_tx_start_d      <= 1'b0;
        phy_tx_busy         <= 1'b0;
        phy_tx_pending      <= 1'b0;
        mcs_reg             <= 4'd0;
        psdu_len_reg        <= 12'd0;
        data_scram_seed_reg <= 7'd0;
    end else begin
        phy_tx_start_d <= phy_tx_start;

        if (phy_tx_done) begin
            phy_tx_busy    <= 1'b0;
            phy_tx_pending <= 1'b0;
        end else if (phy_tx_start_accept) begin
            phy_tx_busy    <= 1'b1;
            phy_tx_pending <= 1'b0;
        end else if (~phy_tx_busy && ~phy_tx_pending && phy_tx_start_req) begin
            phy_tx_pending      <= 1'b1;
            mcs_reg             <= mcs;
            psdu_len_reg        <= psdu_len;
            data_scram_seed_reg <= data_scram_seed;
        end
    end
end

//fsm1
tx_fsm1_bb_gen fsm1(
    .clk(clk),
    .arest(arest),

    .phy_tx_start(phy_tx_start_int),
    .mcs(mcs_cfg),
    .psdu_len(psdu_len_cfg),
    .data_scram_seed(data_scram_seed_cfg),
    .bram_din(bram_din),
    .bram_addr(bram_addr),

    .enc_iready(enc_iready),
    .enc_idata(enc_idata),
    .enc_ivalid(enc_ivalid),
    .enc_ilast(enc_ilast)
);

//fsm2
tx_fsm2_mod_ifft fsm2(
    .clk(clk),
    .arest(arest),

    .mcs(mcs_cfg),

    .enc_oready(enc_oready),
    .enc_ovalid(enc_ovalid),
    .enc_odata(enc_odata),
    .enc_olast(enc_olast),

    .pkt_space(pkt_space),
    .pkt_iready(pkt_iready),
    .pkt_ivalid(pkt_ivalid),
    .pkt_ilast(pkt_ilast),

    .cp_space(cp_space),
    .cp_iready(cp_iready),
    .cp_ivalid(cp_ivalid),
    .pkt_cp_idata(pkt_cp_idata)
);

//fsm3
tx_fsm3_rf_out fsm3(
    .clk(clk),
    .arest(arest),
    .phy_tx_start(phy_tx_start_int),
    .phy_tx_done(phy_tx_done),

    .cp_ovalid(cp_ovalid),
    .cp_odata(cp_odata),
    .cp_oready(cp_oready),

    .pkt_ovalid(pkt_ovalid),
    .pkt_odata(pkt_odata),
    .pkt_olast(pkt_olast),
    .pkt_oready(pkt_oready),

    .tx_iq_iready(tx_iq_iready),
    .tx_iq_ivalid(tx_iq_ivalid),
    .tx_iq_idata(tx_iq_idata)
);

//fsm1->fsm2 FIFO
axi_fifo_bram #(.WIDTH(2), .SIZE(10)) enc_fifo(
    .clk(clk), .reset(arest), .clear(arest),
    .i_tdata(enc_idata), .i_tvalid(enc_ivalid), .i_tready(enc_iready), .i_tlast(enc_ilast),
    .o_tdata(enc_odata), .o_tvalid(enc_ovalid), .o_tready(enc_oready), .o_tlast(enc_olast),
    .space(), .occupied()
);

//fsm2->fsm3 FIFO
axi_fifo_bram #(.WIDTH(32), .SIZE(8)) pkt_fifo(
    .clk(clk), .reset(arest), .clear(arest),
    .i_tdata(pkt_cp_idata), .i_tvalid(pkt_ivalid), .i_tready(pkt_iready), .i_tlast(pkt_ilast),
    .o_tdata(pkt_odata), .o_tvalid(pkt_ovalid), .o_tready(pkt_oready), .o_tlast(pkt_olast),
    .space(pkt_space), .occupied()
);

//fsm2->fsm3 FIFO
axi_fifo_bram #(.WIDTH(32), .SIZE(6)) cp_fifo(
    .clk(clk), .reset(arest), .clear(arest),
    .i_tdata(pkt_cp_idata), .i_tvalid(cp_ivalid), .i_tready(cp_iready), .i_tlast(0),
    .o_tdata(cp_odata), .o_tvalid(cp_ovalid), .o_tready(cp_oready), .o_tlast(),
    .space(cp_space), .occupied()
);

endmodule
