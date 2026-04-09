`timescale 1ns / 1ps

module ofdm_tx_top (
    input  wire clk,
    input  wire arest,

    input  wire ,
    output reg  ,

    input  wire ,
    input  wire ,
    output reg  ,

    input  wire ,
    output reg  ,
    output wire ,
    output wire 
);

//fsm1
tx_fsm1_bb_gen fsm1(
    .clk(clk),
    .arest(arest),

    .tx_start(),
    .mcs(),
    .data_scram_seed(),
    .bram_din(),
    .bram_addr(),

    .enc_iready(enc_iready),
    .enc_idata(enc_idata),
    .enc_ivalid(enc_ivalid),
    .enc_ilast(enc_ilast)
);

//fsm2
tx_fsm1_bb_gen fsm2(
    .clk(clk),
    .arest(arest),

    .mcs(),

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

//fsm1->fsm2 FIFO
axi_fifo_bram #(.WIDTH(2), .SIZE(10)) enc_fifo(
    .clk(clk), .reset(arest), .clear(arest),
    .i_tdata(enc_idata), .i_tvalid(enc_ivalid), .i_tready(enc_iready), .i_tlast(enc_ilast),
    .o_tdata(enc_odata), .o_tvalid(enc_ovalid), .o_tready(enc_oready), .o_tlast(enc_olast),
    .space(), .occupied()
);

//fsm2->fsm3 FIFO
axi_fifo_bram #(.WIDTH(2), .SIZE(8)) pkt_fifo(
    .clk(clk), .reset(arest), .clear(arest),
    .i_tdata(pkt_cp_idata), .i_tvalid(pkt_ivalid), .i_tready(pkt_iready), .i_tlast(pkt_ilast),
    .o_tdata(pkt_odata), .o_tvalid(pkt_ovalid), .o_tready(pkt_oready), .o_tlast(pkt_olast),
    .space(pkt_space), .occupied()
);

//fsm2->fsm3 FIFO
axi_fifo_bram #(.WIDTH(2), .SIZE(6)) cp_fifo(
    .clk(clk), .reset(arest), .clear(arest),
    .i_tdata(pkt_cp_idata), .i_tvalid(cp_ivalid), .i_tready(cp_iready), .i_tlast(0),
    .o_tdata(cp_odata), .o_tvalid(cp_ovalid), .o_tready(cp_oready), .o_tlast(),
    .space(cp_space), .occupied()
);

endmodule
