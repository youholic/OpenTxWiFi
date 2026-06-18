// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026  youholic
//
// Project:     OpenTxWiFi - IEEE 802.11a TX-only PHY for Zynq 7010
// Module:      tx_sys_wrap
// Description: System-level glue wrapper. Instantiates tx_ctrl_regs and tx_top,
//              connects the control path, and exposes:
//                - One AXI4-Lite slave port (to AXI Interconnect)
//                - One PSDU BRAM port (to AXI BRAM Controller, same clock domain)
//                - ILA probe outputs for tx_iq_idata / tx_iq_ivalid
//

`timescale 1ns / 1ps

module tx_sys_wrap (
    //--------------------------------------------------------------------
    // Global clock / reset
    //   clk        : clk_20m from clk_wiz (single PL clock domain)
    //   peripheral_aresetn : active-low, from proc_sys_reset output
    //--------------------------------------------------------------------
    input  wire        clk,
    input  wire        peripheral_aresetn,

    //--------------------------------------------------------------------
    // AXI4-Lite slave (from AXI Interconnect → PS GP port)
    //--------------------------------------------------------------------
    // Write address channel
    input  wire [4:0]  s_axi_awaddr,
    input  wire        s_axi_awvalid,
    output wire        s_axi_awready,

    // Write data channel
    input  wire [31:0] s_axi_wdata,
    input  wire [3:0]  s_axi_wstrb,
    input  wire        s_axi_wvalid,
    output wire        s_axi_wready,

    // Write response channel
    output wire [1:0]  s_axi_bresp,
    output wire        s_axi_bvalid,
    input  wire        s_axi_bready,

    // Read address channel
    input  wire [4:0]  s_axi_araddr,
    input  wire        s_axi_arvalid,
    output wire        s_axi_arready,

    // Read data channel
    output wire [31:0] s_axi_rdata,
    output wire [1:0]  s_axi_rresp,
    output wire        s_axi_rvalid,
    input  wire        s_axi_rready,

    //--------------------------------------------------------------------
    // PSDU BRAM port (native BRAM interface, same clk_20m domain)
    //   Connected to the BRAM side of AXI BRAM Controller.
    //   tx_top drives bram_addr; PS writes payload via AXI BRAM Ctrl.
    //--------------------------------------------------------------------
    input  wire [63:0] bram_din,   // BRAM read data → tx_top
    output wire [8:0]  bram_addr,  // tx_top read address → BRAM

    //--------------------------------------------------------------------
    // ILA probe outputs
    //   Connect these directly to an ILA core in the Block Design.
    //   Do NOT add any logic between these wires and the ILA probes.
    //--------------------------------------------------------------------
    output wire [31:0] ila_tx_iq_idata,
    output wire        ila_tx_iq_ivalid
);

//////////////////////////////////////////////////////////////////////////
// Internal wires: tx_ctrl_regs → tx_top
//////////////////////////////////////////////////////////////////////////
wire        ctrl_tx_start;   // one-cycle start pulse
wire        ctrl_sw_reset;   // software reset level
wire [3:0]  ctrl_mcs;
wire [6:0]  ctrl_scram_seed;
wire [11:0] ctrl_psdu_len;

//////////////////////////////////////////////////////////////////////////
// Internal wires: tx_top → tx_ctrl_regs
//////////////////////////////////////////////////////////////////////////
wire        top_tx_done;
wire        top_tx_iq_ivalid;
wire [31:0] top_tx_iq_idata;

//////////////////////////////////////////////////////////////////////////
// Reset derivation
//   peripheral_aresetn : active-low  (proc_sys_reset convention)
//   phy_tx_arest       : active-high (tx_top convention)
//
//   phy_tx_arest is asserted when:
//     a) system reset is active (~peripheral_aresetn), OR
//     b) software pulls sw_reset via TX_CTRL[1]
//
//   See 加速落地计划 §6.4 for rationale.
//////////////////////////////////////////////////////////////////////////
wire phy_tx_arest;
assign phy_tx_arest = ~peripheral_aresetn | ctrl_sw_reset;

//////////////////////////////////////////////////////////////////////////
// IQ ready: tie high
//   ILA is a passive observer and does not generate backpressure.
//   If tx_iq_iready were low, tx_top's internal pipeline would stall
//   and phy_tx_done would never arrive.
//   See 加速落地计划 §6.3.
//////////////////////////////////////////////////////////////////////////
wire tx_iq_iready_int;
assign tx_iq_iready_int = 1'b1; // ILA period: consumer always ready

//////////////////////////////////////////////////////////////////////////
// tx_ctrl_regs instantiation
//////////////////////////////////////////////////////////////////////////
tx_ctrl_regs u_tx_ctrl_regs (
    .clk              (clk),
    .aresetn          (peripheral_aresetn),

    // AXI4-Lite write address channel
    .s_axi_awaddr     (s_axi_awaddr),
    .s_axi_awvalid    (s_axi_awvalid),
    .s_axi_awready    (s_axi_awready),

    // AXI4-Lite write data channel
    .s_axi_wdata      (s_axi_wdata),
    .s_axi_wstrb      (s_axi_wstrb),
    .s_axi_wvalid     (s_axi_wvalid),
    .s_axi_wready     (s_axi_wready),

    // AXI4-Lite write response channel
    .s_axi_bresp      (s_axi_bresp),
    .s_axi_bvalid     (s_axi_bvalid),
    .s_axi_bready     (s_axi_bready),

    // AXI4-Lite read address channel
    .s_axi_araddr     (s_axi_araddr),
    .s_axi_arvalid    (s_axi_arvalid),
    .s_axi_arready    (s_axi_arready),

    // AXI4-Lite read data channel
    .s_axi_rdata      (s_axi_rdata),
    .s_axi_rresp      (s_axi_rresp),
    .s_axi_rvalid     (s_axi_rvalid),
    .s_axi_rready     (s_axi_rready),

    // TX PHY control
    .phy_tx_start     (ctrl_tx_start),
    .sw_reset         (ctrl_sw_reset),
    .mcs              (ctrl_mcs),
    .scram_seed       (ctrl_scram_seed),
    .psdu_len         (ctrl_psdu_len),

    // TX PHY status feedback
    .phy_tx_done      (top_tx_done),
    .tx_iq_ivalid     (top_tx_iq_ivalid),
    .tx_iq_iready     (tx_iq_iready_int)
);

//////////////////////////////////////////////////////////////////////////
// tx_top instantiation
//////////////////////////////////////////////////////////////////////////
tx_top u_tx_top (
    .clk              (clk),
    .phy_tx_arest     (phy_tx_arest),

    .phy_tx_start     (ctrl_tx_start),
    .phy_tx_done      (top_tx_done),

    .mcs              (ctrl_mcs),
    .psdu_len         (ctrl_psdu_len),
    .data_scram_seed  (ctrl_scram_seed),
    .bram_din         (bram_din),
    .bram_addr        (bram_addr),

    .tx_iq_iready     (tx_iq_iready_int),
    .tx_iq_ivalid     (top_tx_iq_ivalid),
    .tx_iq_idata      (top_tx_iq_idata)
);

//////////////////////////////////////////////////////////////////////////
// ILA probe assignments
//   Wire directly to module outputs; the BD tool connects these to an
//   ILA core (depth ≥ 4096, trigger on tx_iq_ivalid rising edge).
//////////////////////////////////////////////////////////////////////////
assign ila_tx_iq_idata  = top_tx_iq_idata;
assign ila_tx_iq_ivalid = top_tx_iq_ivalid;

endmodule
