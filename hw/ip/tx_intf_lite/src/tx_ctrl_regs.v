// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026  youholic
//
// Project:     OpenTxWiFi - IEEE 802.11a TX-only PHY for Zynq 7010
// Module:      tx_ctrl_regs
// Description: Minimal AXI4-Lite slave register block for PS-PL TX control.
//              Single clock domain (clk_20m), no CDC required.
//
//              Register Map (word-addressed, 32-bit):
//                0x00  TX_ID         R     Magic / version word (read-only)
//                0x04  TX_CTRL       R/W   bit0=start (W1S), bit1=sw_reset
//                0x08  TX_STATUS     R     bit0=busy, bit1=done (sticky), bit2=error
//                0x0C  TX_CFG        R/W   [3:0]=mcs, [10:4]=scram_seed, [22:11]=psdu_len
//                0x10  TX_SAMPLE_CNT R     cumulative (tx_iq_ivalid & tx_iq_iready) count
//
//
//

`timescale 1ns / 1ps

module tx_ctrl_regs (
    //--------------------------------------------------------------------
    // AXI4-Lite slave interface (single clock domain: clk_20m)
    //--------------------------------------------------------------------
    input  wire        clk,
    input  wire        aresetn,          // active-low reset from proc_sys_reset

    // Write address channel
    input  wire [4:0]  s_axi_awaddr,
    input  wire        s_axi_awvalid,
    output reg         s_axi_awready,

    // Write data channel
    input  wire [31:0] s_axi_wdata,
    input  wire [3:0]  s_axi_wstrb,
    input  wire        s_axi_wvalid,
    output reg         s_axi_wready,

    // Write response channel
    output reg  [1:0]  s_axi_bresp,
    output reg         s_axi_bvalid,
    input  wire        s_axi_bready,

    // Read address channel
    input  wire [4:0]  s_axi_araddr,
    input  wire        s_axi_arvalid,
    output reg         s_axi_arready,

    // Read data channel
    output reg  [31:0] s_axi_rdata,
    output reg  [1:0]  s_axi_rresp,
    output reg         s_axi_rvalid,
    input  wire        s_axi_rready,

    //--------------------------------------------------------------------
    // TX PHY control interface (to tx_sys_wrap / tx_top)
    //--------------------------------------------------------------------
    output reg         phy_tx_start,     // one-cycle W1S pulse
    output wire        sw_reset,         // level; caller clears TX_CTRL[1]
    output wire [3:0]  mcs,              // TX_CFG[3:0]
    output wire [6:0]  scram_seed,       // TX_CFG[10:4]
    output wire [11:0] psdu_len,         // TX_CFG[22:11]

    input  wire        phy_tx_done,      // one-cycle pulse from tx_top
    input  wire        tx_iq_ivalid,     // IQ stream valid
    input  wire        tx_iq_iready      // IQ stream ready (1'b1 in tx_sys_wrap)
);

//////////////////////////////////////////////////////////////////////////
// Constants
//////////////////////////////////////////////////////////////////////////
localparam [31:0] C_TX_ID = 32'h0A110001; // 0x0A11 = "TX11a", revision 1

//////////////////////////////////////////////////////////////////////////
// Register storage
//////////////////////////////////////////////////////////////////////////
reg [31:0] reg_tx_ctrl;    // 0x04
reg        status_busy;    // 0x08 bit0
reg        status_done;    // 0x08 bit1 (sticky)
reg        status_error;   // 0x08 bit2
reg [31:0] reg_tx_cfg;     // 0x0C
reg [31:0] reg_sample_cnt; // 0x10

//////////////////////////////////////////////////////////////////////////
// Output field assignments
//////////////////////////////////////////////////////////////////////////
assign sw_reset   = reg_tx_ctrl[1];
assign mcs        = reg_tx_cfg[3:0];
assign scram_seed = reg_tx_cfg[10:4];
assign psdu_len   = reg_tx_cfg[22:11];

//////////////////////////////////////////////////////////////////////////
// AXI write path
//   Both address and data channels are accepted together when both are
//   valid.  The simpler "latch address first" approach is used here:
//   awaddr is captured on awvalid; wdata is processed once awaddr is held.
//   A BRESP of OKAY is sent immediately after the write completes.
//////////////////////////////////////////////////////////////////////////
reg [4:0] wr_addr_lat;
reg       wr_addr_held;     // address has been latched, waiting for wdata

// Write address channel
always @(posedge clk) begin
    if (!aresetn) begin
        s_axi_awready <= 1'b0;
        wr_addr_lat   <= 5'd0;
        wr_addr_held  <= 1'b0;
    end else begin
        s_axi_awready <= 1'b0; // default: deassert

        // Accept address when not already holding one
        if (s_axi_awvalid && !wr_addr_held) begin
            s_axi_awready <= 1'b1;
            wr_addr_lat   <= s_axi_awaddr;
            wr_addr_held  <= 1'b1;
        end

        // Release the held address once write data is accepted
        if (s_axi_wvalid && s_axi_wready) begin
            wr_addr_held <= 1'b0;
        end
    end
end

// Write data channel + register update
always @(posedge clk) begin
    if (!aresetn) begin
        s_axi_wready  <= 1'b0;
        s_axi_bvalid  <= 1'b0;
        s_axi_bresp   <= 2'b00;
        reg_tx_ctrl   <= 32'd0;
        reg_tx_cfg    <= 32'd0;
        phy_tx_start  <= 1'b0;
    end else begin
        phy_tx_start <= 1'b0;   // default: deassert start pulse every cycle

        // Accept write data only when address is held and no response pending
        if (s_axi_wvalid && wr_addr_held && !s_axi_bvalid) begin
            s_axi_wready <= 1'b1;

            case (wr_addr_lat[4:2])
                3'd1: begin // TX_CTRL (0x04)
                    // bit1: sw_reset — direct level write
                    if (s_axi_wstrb[0]) reg_tx_ctrl[1] <= s_axi_wdata[1];

                    // bit0: start — W1S; generate one-cycle pulse
                    if (s_axi_wstrb[0] && s_axi_wdata[0]) begin
                        phy_tx_start <= 1'b1;
                    end
                end
                3'd3: begin // TX_CFG (0x0C)
                    if (s_axi_wstrb[0]) reg_tx_cfg[ 7: 0] <= s_axi_wdata[ 7: 0];
                    if (s_axi_wstrb[1]) reg_tx_cfg[15: 8] <= s_axi_wdata[15: 8];
                    if (s_axi_wstrb[2]) reg_tx_cfg[23:16] <= s_axi_wdata[23:16];
                    if (s_axi_wstrb[3]) reg_tx_cfg[31:24] <= s_axi_wdata[31:24];
                end
                default: ; // TX_ID / TX_STATUS / TX_SAMPLE_CNT: read-only, ignore writes
            endcase

            s_axi_bvalid <= 1'b1;
            s_axi_bresp  <= 2'b00; // OKAY
        end else begin
            s_axi_wready <= 1'b0;
        end

        // Release response once master accepts it
        if (s_axi_bvalid && s_axi_bready) begin
            s_axi_bvalid <= 1'b0;
        end
    end
end

//////////////////////////////////////////////////////////////////////////
// TX status tracking: busy / done / error
//////////////////////////////////////////////////////////////////////////
always @(posedge clk) begin
    if (!aresetn) begin
        status_busy  <= 1'b0;
        status_done  <= 1'b0;
        status_error <= 1'b0;
    end else begin
        // phy_tx_done: completes an in-flight transmission
        if (phy_tx_done) begin
            status_busy <= 1'b0;
            status_done <= 1'b1; // sticky — held until next start
        end

        // phy_tx_start: begin a new transmission
        if (phy_tx_start) begin
            if (status_busy) begin
                // Attempted re-start while busy — flag error, ignore the start
                status_error <= 1'b1;
            end else begin
                status_busy  <= 1'b1;
                status_done  <= 1'b0; // implicit clear of previous done
                status_error <= 1'b0;
            end
        end
    end
end

//////////////////////////////////////////////////////////////////////////
// TX_SAMPLE_CNT: cumulative IQ sample count for one frame
//////////////////////////////////////////////////////////////////////////
always @(posedge clk) begin
    if (!aresetn) begin
        reg_sample_cnt <= 32'd0;
    end else begin
        if (phy_tx_start && !status_busy) begin
            // Reset counter at the start of each new frame
            reg_sample_cnt <= 32'd0;
        end else if (tx_iq_ivalid && tx_iq_iready) begin
            reg_sample_cnt <= reg_sample_cnt + 1'b1;
        end
    end
end

//////////////////////////////////////////////////////////////////////////
// AXI read path (single-cycle response)
//////////////////////////////////////////////////////////////////////////
always @(posedge clk) begin
    if (!aresetn) begin
        s_axi_arready <= 1'b0;
        s_axi_rvalid  <= 1'b0;
        s_axi_rdata   <= 32'd0;
        s_axi_rresp   <= 2'b00;
    end else begin
        s_axi_arready <= 1'b0; // default: deassert

        // Accept read address and return data in the same cycle
        if (s_axi_arvalid && !s_axi_rvalid) begin
            s_axi_arready <= 1'b1;
            s_axi_rvalid  <= 1'b1;
            s_axi_rresp   <= 2'b00; // OKAY

            case (s_axi_araddr[4:2])
                3'd0: s_axi_rdata <= C_TX_ID;
                3'd1: s_axi_rdata <= reg_tx_ctrl;
                3'd2: s_axi_rdata <= {29'd0, status_error, status_done, status_busy};
                3'd3: s_axi_rdata <= reg_tx_cfg;
                3'd4: s_axi_rdata <= reg_sample_cnt;
                default: s_axi_rdata <= 32'hDEAD_BEEF;
            endcase
        end

        // Deassert rvalid once master accepts read data
        if (s_axi_rvalid && s_axi_rready) begin
            s_axi_rvalid <= 1'b0;
        end
    end
end

endmodule
