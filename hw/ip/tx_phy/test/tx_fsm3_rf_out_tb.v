`timescale 1ns / 1ps

module tx_fsm3_rf_out_tb;

parameter integer TESTCASE = 0;

reg         clk;
reg         arest;
reg         phy_tx_start;
wire        phy_tx_done;

reg         cp_ovalid;
reg  [31:0] cp_odata;
wire        cp_oready;

reg         pkt_ovalid;
reg  [31:0] pkt_odata;
reg         pkt_olast;
wire        pkt_oready;

reg         tx_iq_iready;
wire        tx_iq_ivalid;
wire [31:0] tx_iq_idata;

tx_fsm3_rf_out dut (
    .clk(clk),
    .arest(arest),
    .phy_tx_start(phy_tx_start),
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

integer cycle_count;
integer total_case_count;
integer passed_case_count;
integer failed_case_count;
integer current_case_fail_count;
integer current_case_id;

localparam integer TC_FSM3_001 = 1;
localparam integer TC_FSM3_002 = 2;
localparam integer TC_FSM3_003 = 3;
localparam integer TC_FSM3_004 = 4;
localparam integer TC_FSM3_005 = 5;
localparam integer TC_FSM3_006 = 6;
localparam integer TC_FSM3_007 = 7;

localparam integer PHASE_NONE = 0;
localparam integer PHASE_RESET = 1;
localparam integer PHASE_IDLE = 2;
localparam integer PHASE_DRIVE = 3;
localparam integer PHASE_CAPTURE = 4;
localparam integer PHASE_DONE = 5;

localparam integer FSM3_IDLE = 0;
localparam integer FSM3_L_STF = 1;
localparam integer FSM3_L_LTF = 2;
localparam integer FSM3_CP_DATA = 3;
localparam integer FSM3_PKT_DATA = 4;

localparam integer INPUT_SLOTS = 4;
localparam integer CP_STREAM_STRIDE = 256;
localparam integer PKT_STREAM_STRIDE = 1024;
localparam integer CAPTURE_SLOTS = 6;
localparam integer CAPTURE_STRIDE = 2048;

integer phase;
reg [8*64-1:0] current_case_name;

reg [31:0] cp_stream_mem [0:(INPUT_SLOTS * CP_STREAM_STRIDE)-1];
reg [31:0] pkt_stream_mem [0:(INPUT_SLOTS * PKT_STREAM_STRIDE)-1];

reg [31:0] capture_data_mem [0:(CAPTURE_SLOTS * CAPTURE_STRIDE)-1];
reg [2:0]  capture_state_mem [0:(CAPTURE_SLOTS * CAPTURE_STRIDE)-1];

reg enable_freeze_check;
reg freeze_prev_valid;
reg [2:0] freeze_prev_state;
reg [7:0] freeze_prev_cnt;

//////////////////////////////////////////////////////////////////////////
// Pure helpers
//////////////////////////////////////////////////////////////////////////
function has_unknown_1;
    input value;
    begin
        has_unknown_1 = (value !== 1'b0) && (value !== 1'b1);
    end
endfunction

function has_unknown_3;
    input [2:0] value;
    begin
        has_unknown_3 = (^value === 1'bx);
    end
endfunction

function has_unknown_32;
    input [31:0] value;
    begin
        has_unknown_32 = (^value === 1'bx);
    end
endfunction

function [8*64-1:0] testcase_name;
    input integer case_id;
    begin
        case (case_id)
            TC_FSM3_001: testcase_name = "TC-FSM3-001 reset and idle behavior";
            TC_FSM3_002: testcase_name = "TC-FSM3-002 preamble length";
            TC_FSM3_003: testcase_name = "TC-FSM3-003 single symbol send";
            TC_FSM3_004: testcase_name = "TC-FSM3-004 multi-symbol send";
            TC_FSM3_005: testcase_name = "TC-FSM3-005 tx_iq_iready backpressure";
            TC_FSM3_006: testcase_name = "TC-FSM3-006 pkt_olast tail and done";
            TC_FSM3_007: testcase_name = "TC-FSM3-007 two frames back-to-back";
            default: testcase_name = "TC-FSM3-UNKNOWN";
        endcase
    end
endfunction

function [31:0] get_cp_word;
    input integer slot;
    input integer idx;
    integer flat_idx;
    begin
        if (slot < 0 || slot >= INPUT_SLOTS || idx < 0 || idx >= CP_STREAM_STRIDE) begin
            get_cp_word = 32'hxxxx_xxxx;
        end else begin
            flat_idx = slot * CP_STREAM_STRIDE + idx;
            get_cp_word = cp_stream_mem[flat_idx];
        end
    end
endfunction

function [31:0] get_pkt_word;
    input integer slot;
    input integer idx;
    integer flat_idx;
    begin
        if (slot < 0 || slot >= INPUT_SLOTS || idx < 0 || idx >= PKT_STREAM_STRIDE) begin
            get_pkt_word = 32'hxxxx_xxxx;
        end else begin
            flat_idx = slot * PKT_STREAM_STRIDE + idx;
            get_pkt_word = pkt_stream_mem[flat_idx];
        end
    end
endfunction

function [31:0] get_capture_data;
    input integer slot;
    input integer idx;
    integer flat_idx;
    begin
        if (slot < 0 || slot >= CAPTURE_SLOTS || idx < 0 || idx >= CAPTURE_STRIDE) begin
            get_capture_data = 32'hxxxx_xxxx;
        end else begin
            flat_idx = slot * CAPTURE_STRIDE + idx;
            get_capture_data = capture_data_mem[flat_idx];
        end
    end
endfunction

function [2:0] get_capture_state;
    input integer slot;
    input integer idx;
    integer flat_idx;
    begin
        if (slot < 0 || slot >= CAPTURE_SLOTS || idx < 0 || idx >= CAPTURE_STRIDE) begin
            get_capture_state = 3'bxxx;
        end else begin
            flat_idx = slot * CAPTURE_STRIDE + idx;
            get_capture_state = capture_state_mem[flat_idx];
        end
    end
endfunction

///////////////////////////////////////////////////////////////////////////////
// Infrastructure helpers
///////////////////////////////////////////////////////////////////////////////
task automatic record_fail;
    input [8*180-1:0] msg;
    begin
        current_case_fail_count = current_case_fail_count + 1;
        $display("FAIL: testcase=%0d cycle=%0d %0s", current_case_id, cycle_count, msg);
    end
endtask

task automatic clear_input_stream_mem;
    integer idx;
    begin
        for (idx = 0; idx < INPUT_SLOTS * CP_STREAM_STRIDE; idx = idx + 1) begin
            cp_stream_mem[idx] = 32'h0000_0000;
        end
        for (idx = 0; idx < INPUT_SLOTS * PKT_STREAM_STRIDE; idx = idx + 1) begin
            pkt_stream_mem[idx] = 32'h0000_0000;
        end
    end
endtask

task automatic clear_capture_mem;
    integer idx;
    begin
        for (idx = 0; idx < CAPTURE_SLOTS * CAPTURE_STRIDE; idx = idx + 1) begin
            capture_data_mem[idx] = 32'h0000_0000;
            capture_state_mem[idx] = 3'd0;
        end
    end
endtask

task automatic clear_freeze_snapshot;
    begin
        freeze_prev_valid = 1'b0;
        freeze_prev_state = 3'd0;
        freeze_prev_cnt = 8'd0;
    end
endtask

task automatic store_capture_sample;
    input integer slot;
    input integer idx;
    input [31:0] data_word;
    input [2:0] state_word;
    integer flat_idx;
    begin
        if (slot < 0 || slot >= CAPTURE_SLOTS || idx < 0 || idx >= CAPTURE_STRIDE) begin
            record_fail("store_capture_sample got invalid slot/index");
        end else begin
            flat_idx = slot * CAPTURE_STRIDE + idx;
            capture_data_mem[flat_idx] = data_word;
            capture_state_mem[flat_idx] = state_word;
        end
    end
endtask

task automatic tb_init;
    begin
        clk = 1'b0;
        arest = 1'b1;
        phy_tx_start = 1'b0;

        cp_ovalid = 1'b0;
        cp_odata = 32'h0000_0000;
        pkt_ovalid = 1'b0;
        pkt_odata = 32'h0000_0000;
        pkt_olast = 1'b0;
        tx_iq_iready = 1'b1;

        cycle_count = 0;
        total_case_count = 0;
        passed_case_count = 0;
        failed_case_count = 0;
        current_case_fail_count = 0;
        current_case_id = 0;
        current_case_name = "";
        phase = PHASE_NONE;

        enable_freeze_check = 1'b0;
        clear_freeze_snapshot();
        clear_input_stream_mem();
        clear_capture_mem();
    end
endtask

task automatic start_case;
    input integer case_id;
    begin
        total_case_count = total_case_count + 1;
        current_case_id = case_id;
        current_case_name = testcase_name(case_id);
        current_case_fail_count = 0;

        arest = 1'b1;
        phy_tx_start = 1'b0;
        cp_ovalid = 1'b0;
        cp_odata = 32'h0000_0000;
        pkt_ovalid = 1'b0;
        pkt_odata = 32'h0000_0000;
        pkt_olast = 1'b0;
        tx_iq_iready = 1'b1;

        phase = PHASE_NONE;
        enable_freeze_check = 1'b0;
        clear_freeze_snapshot();
        clear_input_stream_mem();
        clear_capture_mem();

        $display("INFO: start testcase=%0d name=%0s", current_case_id, current_case_name);
    end
endtask

task automatic finish_case;
    begin
        phase = PHASE_DONE;
        if (current_case_fail_count == 0) begin
            passed_case_count = passed_case_count + 1;
            $display("PASS: testcase=%0d name=%0s", current_case_id, current_case_name);
        end else begin
            failed_case_count = failed_case_count + 1;
            $display("FAIL: testcase=%0d name=%0s fail_count=%0d",
                current_case_id, current_case_name, current_case_fail_count);
        end
    end
endtask

////////////////////////////////////////////////////////////////////////////////////
// Common drive helpers
////////////////////////////////////////////////////////////////////////////////////
task automatic apply_reset_cycles;
    input integer reset_cycles;
    integer idx;
    begin
        arest = 1'b1;
        phy_tx_start = 1'b0;
        cp_ovalid = 1'b0;
        cp_odata = 32'h0000_0000;
        pkt_ovalid = 1'b0;
        pkt_odata = 32'h0000_0000;
        pkt_olast = 1'b0;
        tx_iq_iready = 1'b1;
        phase = PHASE_NONE;

        @(posedge clk);
        phase = PHASE_RESET;
        for (idx = 1; idx < reset_cycles; idx = idx + 1) begin
            @(posedge clk);
        end
    end
endtask

task automatic hold_idle_cycles;
    input integer idle_cycles;
    integer idx;
    begin
        phase = PHASE_IDLE;
        arest = 1'b0;
        phy_tx_start = 1'b0;
        cp_ovalid = 1'b0;
        cp_odata = 32'h0000_0000;
        pkt_ovalid = 1'b0;
        pkt_odata = 32'h0000_0000;
        pkt_olast = 1'b0;
        tx_iq_iready = 1'b1;
        for (idx = 0; idx < idle_cycles; idx = idx + 1) begin
            @(posedge clk);
        end
    end
endtask

task automatic pulse_phy_tx_start;
    begin
        @(negedge clk);
        phy_tx_start = 1'b1;
        @(posedge clk);
        @(negedge clk);
        phy_tx_start = 1'b0;
    end
endtask

task automatic load_cp_stream_pattern;
    input integer slot;
    input integer symbol_count;
    input integer pattern_id;
    integer idx;
    integer cp_count;
    integer flat_idx;
    reg [31:0] value;
    begin
        cp_count = symbol_count * 16;
        if (slot < 0 || slot >= INPUT_SLOTS || cp_count < 0 || cp_count > CP_STREAM_STRIDE) begin
            record_fail("load_cp_stream_pattern got invalid slot or count");
        end else begin
            for (idx = 0; idx < cp_count; idx = idx + 1) begin
                case (pattern_id)
                    0: value = 32'hC100_0000 + idx[31:0];
                    1: value = 32'hC200_0000 + {16'h0000, (idx[7:0] ^ 8'h5A), idx[7:0]};
                    2: value = 32'hC300_0000 + {8'h00, idx[7:0], (idx[7:0] + 8'h11), (idx[7:0] ^ 8'hA5)};
                    default: value = 32'hC400_0000 + idx[31:0];
                endcase
                flat_idx = slot * CP_STREAM_STRIDE + idx;
                cp_stream_mem[flat_idx] = value;
            end
        end
    end
endtask

task automatic load_pkt_stream_pattern;
    input integer slot;
    input integer symbol_count;
    input integer pattern_id;
    integer idx;
    integer pkt_count;
    integer flat_idx;
    reg [31:0] value;
    begin
        pkt_count = symbol_count * 64;
        if (slot < 0 || slot >= INPUT_SLOTS || pkt_count < 0 || pkt_count > PKT_STREAM_STRIDE) begin
            record_fail("load_pkt_stream_pattern got invalid slot or count");
        end else begin
            for (idx = 0; idx < pkt_count; idx = idx + 1) begin
                case (pattern_id)
                    0: value = 32'hD100_0000 + idx[31:0];
                    1: value = 32'hD200_0000 + {8'h00, (idx[7:0] ^ 8'h3C), idx[7:0], (idx[7:0] + 8'h07)};
                    2: value = 32'hD300_0000 + {4'h0, idx[11:0], 8'hA5, idx[7:0]};
                    default: value = 32'hD400_0000 + idx[31:0];
                endcase
                flat_idx = slot * PKT_STREAM_STRIDE + idx;
                pkt_stream_mem[flat_idx] = value;
            end
        end
    end
endtask

task automatic drive_cp_pkt_stream;
    input integer cp_slot;
    input integer pkt_slot;
    input integer cp_count;
    input integer pkt_count;
    input integer timeout_cycles;

    output integer cp_handshake_count;
    output integer pkt_handshake_count;
    output integer pkt_last_seen_count;
    output integer pkt_last_seen_pos;

    integer iter_count;
    begin
        cp_handshake_count = 0;
        pkt_handshake_count = 0;
        pkt_last_seen_count = 0;
        pkt_last_seen_pos = -1;
        iter_count = 0;

        phase = PHASE_DRIVE;
        arest = 1'b0;
        phy_tx_start = 1'b0;

        while ((cp_handshake_count < cp_count) || (pkt_handshake_count < pkt_count)) begin
            @(negedge clk);

            if (cp_handshake_count < cp_count) begin
                cp_ovalid = 1'b1;
                cp_odata = get_cp_word(cp_slot, cp_handshake_count);
            end else begin
                cp_ovalid = 1'b0;
                cp_odata = 32'h0000_0000;
            end

            if (pkt_handshake_count < pkt_count) begin
                pkt_ovalid = 1'b1;
                pkt_odata = get_pkt_word(pkt_slot, pkt_handshake_count);
                pkt_olast = (pkt_handshake_count == pkt_count - 1);
            end else begin
                pkt_ovalid = 1'b0;
                pkt_odata = 32'h0000_0000;
                pkt_olast = 1'b0;
            end

            @(posedge clk);
            #1;
            iter_count = iter_count + 1;

            if (cp_ovalid && cp_oready) begin
                cp_handshake_count = cp_handshake_count + 1;
            end

            if (pkt_ovalid && pkt_oready) begin
                if (pkt_olast) begin
                    pkt_last_seen_count = pkt_last_seen_count + 1;
                    pkt_last_seen_pos = pkt_handshake_count;
                end
                pkt_handshake_count = pkt_handshake_count + 1;
            end

            if (iter_count > timeout_cycles) begin
                record_fail("drive_cp_pkt_stream watchdog timeout");
                cp_handshake_count = cp_count;
                pkt_handshake_count = pkt_count;
            end
        end

        @(negedge clk);
        cp_ovalid = 1'b0;
        cp_odata = 32'h0000_0000;
        pkt_ovalid = 1'b0;
        pkt_odata = 32'h0000_0000;
        pkt_olast = 1'b0;
    end
endtask

task automatic drive_tx_iq_backpressure;
    input integer trig0_pos;
    input integer trig0_cycles;
    input integer trig1_pos;
    input integer trig1_cycles;
    input integer trig2_pos;
    input integer trig2_cycles;
    input integer timeout_cycles;

    output integer accepted_count;
    output integer stall_cycle_count;
    output integer done_rise_count;

    integer iter_count;
    integer hold_cycles;
    reg trig0_done;
    reg trig1_done;
    reg trig2_done;
    reg prev_done;
    begin
        accepted_count = 0;
        stall_cycle_count = 0;
        done_rise_count = 0;
        iter_count = 0;
        hold_cycles = 0;
        trig0_done = 1'b0;
        trig1_done = 1'b0;
        trig2_done = 1'b0;
        prev_done = phy_tx_done;

        while (done_rise_count == 0) begin
            @(negedge clk);

            if (hold_cycles > 0) begin
                tx_iq_iready = 1'b0;
                hold_cycles = hold_cycles - 1;
                stall_cycle_count = stall_cycle_count + 1;
            end else if (!trig0_done && trig0_cycles > 0 && accepted_count == trig0_pos) begin
                tx_iq_iready = 1'b0;
                hold_cycles = trig0_cycles - 1;
                trig0_done = 1'b1;
                stall_cycle_count = stall_cycle_count + 1;
            end else if (!trig1_done && trig1_cycles > 0 && accepted_count == trig1_pos) begin
                tx_iq_iready = 1'b0;
                hold_cycles = trig1_cycles - 1;
                trig1_done = 1'b1;
                stall_cycle_count = stall_cycle_count + 1;
            end else if (!trig2_done && trig2_cycles > 0 && accepted_count == trig2_pos) begin
                tx_iq_iready = 1'b0;
                hold_cycles = trig2_cycles - 1;
                trig2_done = 1'b1;
                stall_cycle_count = stall_cycle_count + 1;
            end else begin
                tx_iq_iready = 1'b1;
            end

            @(posedge clk);
            #1;
            iter_count = iter_count + 1;

            if (tx_iq_ivalid && tx_iq_iready) begin
                accepted_count = accepted_count + 1;
            end

            if (!prev_done && phy_tx_done) begin
                done_rise_count = done_rise_count + 1;
            end
            prev_done = phy_tx_done;

            if (iter_count > timeout_cycles) begin
                record_fail("drive_tx_iq_backpressure watchdog timeout");
                done_rise_count = 1;
            end
        end

        @(negedge clk);
        tx_iq_iready = 1'b1;
    end
endtask

task automatic capture_preamble_until_cp_data;
    input integer capture_slot;
    input integer timeout_cycles;

    output integer stf_valid_count;
    output integer ltf_valid_count;
    output integer total_valid_count;
    output integer entered_cp_data;

    integer idx;
    reg [2:0] sampled_state;
    reg [31:0] sampled_data;
    reg sampled_valid;
    reg sampled_ready;
    begin
        stf_valid_count = 0;
        ltf_valid_count = 0;
        total_valid_count = 0;
        entered_cp_data = 0;

        phase = PHASE_CAPTURE;

        begin : capture_loop
            for (idx = 0; idx < timeout_cycles; idx = idx + 1) begin
                @(negedge clk);
                sampled_state = dut.FSM3_curr_state;
                sampled_data = tx_iq_idata;
                sampled_valid = tx_iq_ivalid;
                sampled_ready = tx_iq_iready;

                @(posedge clk);
                #1;

                if (sampled_valid && sampled_ready) begin
                    store_capture_sample(capture_slot, total_valid_count, sampled_data, sampled_state);

                    if (sampled_state == FSM3_L_STF) begin
                        stf_valid_count = stf_valid_count + 1;
                    end else if (sampled_state == FSM3_L_LTF) begin
                        ltf_valid_count = ltf_valid_count + 1;
                    end else begin
                        record_fail("preamble capture got valid sample outside L_STF/L_LTF");
                    end

                    total_valid_count = total_valid_count + 1;
                end

                if (dut.FSM3_curr_state == FSM3_CP_DATA) begin
                    entered_cp_data = 1;
                    disable capture_loop;
                end
            end
        end

        if (entered_cp_data == 0) begin
            record_fail("capture_preamble_until_cp_data timed out");
        end

        phase = PHASE_NONE;
    end
endtask

task automatic capture_iq_stream_until_done;
    input integer capture_slot;
    input integer timeout_cycles;

    output integer total_valid_count;
    output integer stf_valid_count;
    output integer ltf_valid_count;
    output integer cp_valid_count;
    output integer pkt_valid_count;
    output integer done_rise_count;
    output integer done_rise_pos;

    integer idx;
    reg [2:0] sampled_state;
    reg [31:0] sampled_data;
    reg sampled_valid;
    reg sampled_ready;
    reg sampled_done_prev;
    begin
        total_valid_count = 0;
        stf_valid_count = 0;
        ltf_valid_count = 0;
        cp_valid_count = 0;
        pkt_valid_count = 0;
        done_rise_count = 0;
        done_rise_pos = -1;
        sampled_done_prev = phy_tx_done;

        phase = PHASE_CAPTURE;

        begin : capture_loop
            for (idx = 0; idx < timeout_cycles; idx = idx + 1) begin
                @(negedge clk);
                sampled_state = dut.FSM3_curr_state;
                sampled_data = tx_iq_idata;
                sampled_valid = tx_iq_ivalid;
                sampled_ready = tx_iq_iready;

                @(posedge clk);
                #1;

                if (sampled_valid && sampled_ready) begin
                    store_capture_sample(capture_slot, total_valid_count, sampled_data, sampled_state);

                    case (sampled_state)
                        FSM3_L_STF: stf_valid_count = stf_valid_count + 1;
                        FSM3_L_LTF: ltf_valid_count = ltf_valid_count + 1;
                        FSM3_CP_DATA: cp_valid_count = cp_valid_count + 1;
                        FSM3_PKT_DATA: pkt_valid_count = pkt_valid_count + 1;
                        default: record_fail("valid IQ sample captured in illegal state");
                    endcase

                    total_valid_count = total_valid_count + 1;
                end

                if (!sampled_done_prev && phy_tx_done) begin
                    done_rise_count = done_rise_count + 1;
                    if (sampled_valid && sampled_ready) begin
                        done_rise_pos = total_valid_count - 1;
                    end else begin
                        done_rise_pos = -2;
                        record_fail("phy_tx_done rose without valid accepted sample");
                    end
                    disable capture_loop;
                end

                sampled_done_prev = phy_tx_done;
            end
        end

        if (done_rise_count == 0) begin
            record_fail("capture_iq_stream_until_done timed out before phy_tx_done");
        end

        phase = PHASE_NONE;
    end
endtask

////////////////////////////////////////////////////////////////////////////////////
// Check layer
////////////////////////////////////////////////////////////////////////////////////
task automatic check_preamble_lengths;
    input integer stf_valid_count;
    input integer ltf_valid_count;
    input integer total_valid_count;
    begin
        if (stf_valid_count != 160) begin
            $display("INFO: testcase=%0d expected_stf=160 actual_stf=%0d",
                current_case_id, stf_valid_count);
            record_fail("L-STF length mismatch");
        end
        if (ltf_valid_count != 160) begin
            $display("INFO: testcase=%0d expected_ltf=160 actual_ltf=%0d",
                current_case_id, ltf_valid_count);
            record_fail("L-LTF length mismatch");
        end
        if (total_valid_count != 320) begin
            $display("INFO: testcase=%0d expected_total=320 actual_total=%0d",
                current_case_id, total_valid_count);
            record_fail("preamble total valid count mismatch");
        end
    end
endtask

task automatic check_frame_lengths;
    input integer symbol_count;
    input integer stf_valid_count;
    input integer ltf_valid_count;
    input integer cp_valid_count;
    input integer pkt_valid_count;
    input integer total_valid_count;
    integer expected_cp;
    integer expected_pkt;
    integer expected_total;
    begin
        expected_cp = symbol_count * 16;
        expected_pkt = symbol_count * 64;
        expected_total = 320 + symbol_count * 80;

        if (stf_valid_count != 160) begin
            record_fail("frame L-STF count mismatch");
        end
        if (ltf_valid_count != 160) begin
            record_fail("frame L-LTF count mismatch");
        end
        if (cp_valid_count != expected_cp) begin
            $display("INFO: testcase=%0d expected_cp=%0d actual_cp=%0d",
                current_case_id, expected_cp, cp_valid_count);
            record_fail("frame CP valid count mismatch");
        end
        if (pkt_valid_count != expected_pkt) begin
            $display("INFO: testcase=%0d expected_pkt=%0d actual_pkt=%0d",
                current_case_id, expected_pkt, pkt_valid_count);
            record_fail("frame PKT valid count mismatch");
        end
        if (total_valid_count != expected_total) begin
            $display("INFO: testcase=%0d expected_total=%0d actual_total=%0d",
                current_case_id, expected_total, total_valid_count);
            record_fail("frame total valid count mismatch");
        end
    end
endtask

task automatic check_done_position;
    input integer done_rise_count;
    input integer done_rise_pos;
    input integer expected_pos;
    begin
        if (done_rise_count != 1) begin
            $display("INFO: testcase=%0d done_rise_count=%0d",
                current_case_id, done_rise_count);
            record_fail("phy_tx_done must rise exactly once");
        end
        if (done_rise_pos != expected_pos) begin
            $display("INFO: testcase=%0d expected_done_pos=%0d actual_done_pos=%0d",
                current_case_id, expected_pos, done_rise_pos);
            record_fail("phy_tx_done rise position mismatch");
        end
    end
endtask

task automatic check_cp_pkt_handshakes;
    input integer actual_cp_hs;
    input integer actual_pkt_hs;
    input integer expected_symbols;
    begin
        if (actual_cp_hs != expected_symbols * 16) begin
            record_fail("CP input handshake count mismatch");
        end
        if (actual_pkt_hs != expected_symbols * 64) begin
            record_fail("PKT input handshake count mismatch");
        end
    end
endtask

task automatic check_state_structure;
    input integer capture_slot;
    input integer symbol_count;
    input integer total_valid_count;
    integer idx;
    integer expected_total;
    reg mismatch_found;
    begin
        mismatch_found = 1'b0;
        expected_total = 320 + symbol_count * 80;

        if (total_valid_count != expected_total) begin
            record_fail("check_state_structure got unexpected total_valid_count");
        end else begin
            for (idx = 0; idx < 160; idx = idx + 1) begin
                if (get_capture_state(capture_slot, idx) !== FSM3_L_STF) begin
                    mismatch_found = 1'b1;
                end
            end
            for (idx = 160; idx < 320; idx = idx + 1) begin
                if (get_capture_state(capture_slot, idx) !== FSM3_L_LTF) begin
                    mismatch_found = 1'b1;
                end
            end
            for (idx = 0; idx < symbol_count * 80; idx = idx + 1) begin
                if ((idx % 80) < 16) begin
                    if (get_capture_state(capture_slot, 320 + idx) !== FSM3_CP_DATA) begin
                        mismatch_found = 1'b1;
                    end
                end else begin
                    if (get_capture_state(capture_slot, 320 + idx) !== FSM3_PKT_DATA) begin
                        mismatch_found = 1'b1;
                    end
                end
            end
        end

        if (mismatch_found) begin
            record_fail("output state structure is not STF/LTF/(16CP+64PKT)*S");
        end
    end
endtask

task automatic check_payload_mapping;
    input integer capture_slot;
    input integer cp_slot;
    input integer pkt_slot;
    input integer symbol_count;
    integer sym;
    integer idx;
    integer cp_idx;
    integer pkt_idx;
    integer cap_idx;
    reg mismatch_found;
    begin
        mismatch_found = 1'b0;
        cp_idx = 0;
        pkt_idx = 0;

        for (sym = 0; sym < symbol_count; sym = sym + 1) begin
            for (idx = 0; idx < 16; idx = idx + 1) begin
                cap_idx = 320 + sym * 80 + idx;
                if (get_capture_data(capture_slot, cap_idx) !== get_cp_word(cp_slot, cp_idx)) begin
                    mismatch_found = 1'b1;
                end
                cp_idx = cp_idx + 1;
            end
            for (idx = 0; idx < 64; idx = idx + 1) begin
                cap_idx = 320 + sym * 80 + 16 + idx;
                if (get_capture_data(capture_slot, cap_idx) !== get_pkt_word(pkt_slot, pkt_idx)) begin
                    mismatch_found = 1'b1;
                end
                pkt_idx = pkt_idx + 1;
            end
        end

        if (mismatch_found) begin
            record_fail("captured payload does not match CP/PKT input streams");
        end
    end
endtask

task automatic compare_capture_streams_exact;
    input integer slot_a;
    input integer slot_b;
    input integer sample_count;
    input [8*140-1:0] compare_name;
    integer idx;
    reg mismatch_found;
    begin
        mismatch_found = 1'b0;
        for (idx = 0; idx < sample_count; idx = idx + 1) begin
            if (get_capture_data(slot_a, idx) !== get_capture_data(slot_b, idx)) begin
                mismatch_found = 1'b1;
            end
            if (get_capture_state(slot_a, idx) !== get_capture_state(slot_b, idx)) begin
                mismatch_found = 1'b1;
            end
        end
        if (mismatch_found) begin
            record_fail(compare_name);
        end
    end
endtask

task automatic log_case_metrics;
    input integer symbol_count;
    input integer stf_valid_count;
    input integer ltf_valid_count;
    input integer cp_valid_count;
    input integer pkt_valid_count;
    input integer total_valid_count;
    input integer done_rise_count;
    begin
        $display("INFO: testcase=%0d symbols=%0d stf=%0d ltf=%0d cp=%0d pkt=%0d total=%0d done=%0d",
            current_case_id, symbol_count, stf_valid_count, ltf_valid_count,
            cp_valid_count, pkt_valid_count, total_valid_count, done_rise_count);
    end
endtask

////////////////////////////////////////////////////////////////////////////////////
// Testcases
////////////////////////////////////////////////////////////////////////////////////
task automatic run_tc_001_reset_idle;
    begin
        start_case(TC_FSM3_001);
        apply_reset_cycles(12);
        hold_idle_cycles(24);

        if (dut.FSM3_curr_state !== FSM3_IDLE) begin
            record_fail("FSM3 must stay IDLE after reset and idle");
        end
        if (tx_iq_ivalid !== 1'b0) begin
            record_fail("tx_iq_ivalid must stay 0 during idle");
        end
        if (phy_tx_done !== 1'b0) begin
            record_fail("phy_tx_done must stay 0 during idle testcase");
        end
        if (cp_oready !== 1'b0) begin
            record_fail("cp_oready must stay 0 during idle");
        end
        if (pkt_oready !== 1'b0) begin
            record_fail("pkt_oready must stay 0 during idle");
        end

        finish_case();
    end
endtask

task automatic run_tc_002_preamble_length;
    integer stf_count;
    integer ltf_count;
    integer total_count;
    integer entered_cp_data;
    begin
        start_case(TC_FSM3_002);
        apply_reset_cycles(12);
        hold_idle_cycles(8);
        pulse_phy_tx_start();

        capture_preamble_until_cp_data(0, 20000,
            stf_count, ltf_count, total_count, entered_cp_data);

        if (entered_cp_data != 1) begin
            record_fail("FSM3 did not enter CP_DATA after preamble");
        end
        check_preamble_lengths(stf_count, ltf_count, total_count);
        if (dut.FSM3_curr_state !== FSM3_CP_DATA) begin
            record_fail("FSM3 must be in CP_DATA after preamble");
        end
        if (tx_iq_ivalid !== 1'b0) begin
            record_fail("tx_iq_ivalid must be 0 in CP_DATA when cp_ovalid=0");
        end

        finish_case();
    end
endtask

task automatic run_tc_003_single_symbol;
    integer cp_hs;
    integer pkt_hs;
    integer pkt_last_count;
    integer pkt_last_pos;
    integer total_count;
    integer stf_count;
    integer ltf_count;
    integer cp_count;
    integer pkt_count;
    integer done_count;
    integer done_pos;
    begin
        start_case(TC_FSM3_003);
        apply_reset_cycles(12);
        hold_idle_cycles(8);

        load_cp_stream_pattern(0, 1, 0);
        load_pkt_stream_pattern(0, 1, 0);
        pulse_phy_tx_start();

        fork
            drive_cp_pkt_stream(0, 0, 16, 64, 200000,
                cp_hs, pkt_hs, pkt_last_count, pkt_last_pos);
            capture_iq_stream_until_done(0, 200000,
                total_count, stf_count, ltf_count, cp_count, pkt_count, done_count, done_pos);
        join

        check_cp_pkt_handshakes(cp_hs, pkt_hs, 1);
        if (pkt_last_count != 1 || pkt_last_pos != 63) begin
            record_fail("pkt_olast input handshake position mismatch in single symbol case");
        end
        check_frame_lengths(1, stf_count, ltf_count, cp_count, pkt_count, total_count);
        check_state_structure(0, 1, total_count);
        check_payload_mapping(0, 0, 0, 1);
        check_done_position(done_count, done_pos, 399);
        log_case_metrics(1, stf_count, ltf_count, cp_count, pkt_count, total_count, done_count);

        finish_case();
    end
endtask

task automatic run_tc_004_multi_symbol;
    integer cp_hs;
    integer pkt_hs;
    integer pkt_last_count;
    integer pkt_last_pos;
    integer total_count;
    integer stf_count;
    integer ltf_count;
    integer cp_count;
    integer pkt_count;
    integer done_count;
    integer done_pos;
    begin
        start_case(TC_FSM3_004);
        apply_reset_cycles(12);
        hold_idle_cycles(8);

        load_cp_stream_pattern(0, 3, 1);
        load_pkt_stream_pattern(0, 3, 1);
        pulse_phy_tx_start();

        fork
            drive_cp_pkt_stream(0, 0, 48, 192, 260000,
                cp_hs, pkt_hs, pkt_last_count, pkt_last_pos);
            capture_iq_stream_until_done(0, 260000,
                total_count, stf_count, ltf_count, cp_count, pkt_count, done_count, done_pos);
        join

        check_cp_pkt_handshakes(cp_hs, pkt_hs, 3);
        if (pkt_last_count != 1 || pkt_last_pos != 191) begin
            record_fail("pkt_olast input handshake position mismatch in multi symbol case");
        end
        check_frame_lengths(3, stf_count, ltf_count, cp_count, pkt_count, total_count);
        check_state_structure(0, 3, total_count);
        check_payload_mapping(0, 0, 0, 3);
        check_done_position(done_count, done_pos, 559);
        log_case_metrics(3, stf_count, ltf_count, cp_count, pkt_count, total_count, done_count);

        finish_case();
    end
endtask

task automatic run_tc_005_backpressure;
    integer cp_hs_base;
    integer pkt_hs_base;
    integer pkt_last_count_base;
    integer pkt_last_pos_base;
    integer total_base;
    integer stf_base;
    integer ltf_base;
    integer cp_base;
    integer pkt_base;
    integer done_base;
    integer done_pos_base;

    integer cp_hs_bp;
    integer pkt_hs_bp;
    integer pkt_last_count_bp;
    integer pkt_last_pos_bp;
    integer total_bp;
    integer stf_bp;
    integer ltf_bp;
    integer cp_bp;
    integer pkt_bp;
    integer done_bp;
    integer done_pos_bp;

    integer bp_accept_count;
    integer bp_stall_cycles;
    integer bp_done_count;
    begin
        start_case(TC_FSM3_005);

        apply_reset_cycles(12);
        hold_idle_cycles(8);
        load_cp_stream_pattern(0, 2, 2);
        load_pkt_stream_pattern(0, 2, 2);
        pulse_phy_tx_start();

        fork
            drive_cp_pkt_stream(0, 0, 32, 128, 260000,
                cp_hs_base, pkt_hs_base, pkt_last_count_base, pkt_last_pos_base);
            capture_iq_stream_until_done(0, 260000,
                total_base, stf_base, ltf_base, cp_base, pkt_base, done_base, done_pos_base);
        join

        check_cp_pkt_handshakes(cp_hs_base, pkt_hs_base, 2);
        check_frame_lengths(2, stf_base, ltf_base, cp_base, pkt_base, total_base);
        check_state_structure(0, 2, total_base);
        check_payload_mapping(0, 0, 0, 2);
        check_done_position(done_base, done_pos_base, 479);

        apply_reset_cycles(12);
        hold_idle_cycles(8);
        load_cp_stream_pattern(0, 2, 2);
        load_pkt_stream_pattern(0, 2, 2);
        enable_freeze_check = 1'b1;
        pulse_phy_tx_start();

        fork
            drive_cp_pkt_stream(0, 0, 32, 128, 300000,
                cp_hs_bp, pkt_hs_bp, pkt_last_count_bp, pkt_last_pos_bp);
            drive_tx_iq_backpressure(200, 5, 324, 4, 350, 7, 300000,
                bp_accept_count, bp_stall_cycles, bp_done_count);
            capture_iq_stream_until_done(1, 300000,
                total_bp, stf_bp, ltf_bp, cp_bp, pkt_bp, done_bp, done_pos_bp);
        join
        enable_freeze_check = 1'b0;

        check_cp_pkt_handshakes(cp_hs_bp, pkt_hs_bp, 2);
        check_frame_lengths(2, stf_bp, ltf_bp, cp_bp, pkt_bp, total_bp);
        check_state_structure(1, 2, total_bp);
        check_payload_mapping(1, 0, 0, 2);
        check_done_position(done_bp, done_pos_bp, 479);

        if (total_bp != total_base) begin
            record_fail("backpressure changed output total sample count");
        end
        compare_capture_streams_exact(0, 1, total_base,
            "backpressure output stream must match baseline exactly");

        if (bp_done_count != 1) begin
            record_fail("backpressure helper did not observe exactly one done rise");
        end
        if (bp_accept_count != total_bp) begin
            record_fail("backpressure helper accepted count mismatch with captured total");
        end
        if (bp_stall_cycles <= 0) begin
            record_fail("backpressure testcase did not insert any iready stall");
        end

        log_case_metrics(2, stf_bp, ltf_bp, cp_bp, pkt_bp, total_bp, done_bp);
        finish_case();
    end
endtask

task automatic run_tc_006_pkt_olast_tail;
    integer cp_hs;
    integer pkt_hs;
    integer pkt_last_count;
    integer pkt_last_pos;
    integer total_count;
    integer stf_count;
    integer ltf_count;
    integer cp_count;
    integer pkt_count;
    integer done_count;
    integer done_pos;
    begin
        start_case(TC_FSM3_006);
        apply_reset_cycles(12);
        hold_idle_cycles(8);

        load_cp_stream_pattern(0, 2, 0);
        load_pkt_stream_pattern(0, 2, 1);
        pulse_phy_tx_start();

        fork
            drive_cp_pkt_stream(0, 0, 32, 128, 260000,
                cp_hs, pkt_hs, pkt_last_count, pkt_last_pos);
            capture_iq_stream_until_done(0, 260000,
                total_count, stf_count, ltf_count, cp_count, pkt_count, done_count, done_pos);
        join

        check_cp_pkt_handshakes(cp_hs, pkt_hs, 2);
        if (pkt_last_count != 1 || pkt_last_pos != 127) begin
            record_fail("pkt_olast must be asserted only at final pkt input sample");
        end
        check_frame_lengths(2, stf_count, ltf_count, cp_count, pkt_count, total_count);
        check_state_structure(0, 2, total_count);
        check_payload_mapping(0, 0, 0, 2);
        check_done_position(done_count, done_pos, 479);

        hold_idle_cycles(8);
        if (dut.FSM3_curr_state !== FSM3_IDLE) begin
            record_fail("FSM3 must return to IDLE after frame tail");
        end
        if (tx_iq_ivalid !== 1'b0) begin
            record_fail("tx_iq_ivalid must deassert after frame tail");
        end

        log_case_metrics(2, stf_count, ltf_count, cp_count, pkt_count, total_count, done_count);
        finish_case();
    end
endtask

task automatic run_tc_007_two_frames;
    integer cp_hs_f1;
    integer pkt_hs_f1;
    integer pkt_last_count_f1;
    integer pkt_last_pos_f1;
    integer total_f1;
    integer stf_f1;
    integer ltf_f1;
    integer cp_f1;
    integer pkt_f1;
    integer done_f1;
    integer done_pos_f1;

    integer cp_hs_f2;
    integer pkt_hs_f2;
    integer pkt_last_count_f2;
    integer pkt_last_pos_f2;
    integer total_f2;
    integer stf_f2;
    integer ltf_f2;
    integer cp_f2;
    integer pkt_f2;
    integer done_f2;
    integer done_pos_f2;
    begin
        start_case(TC_FSM3_007);
        apply_reset_cycles(12);
        hold_idle_cycles(8);

        load_cp_stream_pattern(0, 1, 0);
        load_pkt_stream_pattern(0, 1, 0);
        pulse_phy_tx_start();

        fork
            drive_cp_pkt_stream(0, 0, 16, 64, 220000,
                cp_hs_f1, pkt_hs_f1, pkt_last_count_f1, pkt_last_pos_f1);
            capture_iq_stream_until_done(0, 220000,
                total_f1, stf_f1, ltf_f1, cp_f1, pkt_f1, done_f1, done_pos_f1);
        join

        check_cp_pkt_handshakes(cp_hs_f1, pkt_hs_f1, 1);
        check_frame_lengths(1, stf_f1, ltf_f1, cp_f1, pkt_f1, total_f1);
        check_state_structure(0, 1, total_f1);
        check_payload_mapping(0, 0, 0, 1);
        check_done_position(done_f1, done_pos_f1, 399);

        hold_idle_cycles(10);
        if (dut.FSM3_curr_state !== FSM3_IDLE) begin
            record_fail("FSM3 must be IDLE before second frame start");
        end

        load_cp_stream_pattern(1, 2, 1);
        load_pkt_stream_pattern(1, 2, 2);
        pulse_phy_tx_start();

        fork
            drive_cp_pkt_stream(1, 1, 32, 128, 260000,
                cp_hs_f2, pkt_hs_f2, pkt_last_count_f2, pkt_last_pos_f2);
            capture_iq_stream_until_done(1, 260000,
                total_f2, stf_f2, ltf_f2, cp_f2, pkt_f2, done_f2, done_pos_f2);
        join

        check_cp_pkt_handshakes(cp_hs_f2, pkt_hs_f2, 2);
        if (pkt_last_count_f1 != 1 || pkt_last_pos_f1 != 63) begin
            record_fail("frame1 pkt_olast position mismatch");
        end
        if (pkt_last_count_f2 != 1 || pkt_last_pos_f2 != 127) begin
            record_fail("frame2 pkt_olast position mismatch");
        end

        check_frame_lengths(2, stf_f2, ltf_f2, cp_f2, pkt_f2, total_f2);
        check_state_structure(1, 2, total_f2);
        check_payload_mapping(1, 1, 1, 2);
        check_done_position(done_f2, done_pos_f2, 479);

        log_case_metrics(1, stf_f1, ltf_f1, cp_f1, pkt_f1, total_f1, done_f1);
        log_case_metrics(2, stf_f2, ltf_f2, cp_f2, pkt_f2, total_f2, done_f2);
        finish_case();
    end
endtask

task automatic run_selected_cases;
    begin
        case (TESTCASE)
            0: begin
                run_tc_001_reset_idle();
                run_tc_002_preamble_length();
                run_tc_003_single_symbol();
                run_tc_004_multi_symbol();
                run_tc_005_backpressure();
                run_tc_006_pkt_olast_tail();
                run_tc_007_two_frames();
            end
            TC_FSM3_001: run_tc_001_reset_idle();
            TC_FSM3_002: run_tc_002_preamble_length();
            TC_FSM3_003: run_tc_003_single_symbol();
            TC_FSM3_004: run_tc_004_multi_symbol();
            TC_FSM3_005: run_tc_005_backpressure();
            TC_FSM3_006: run_tc_006_pkt_olast_tail();
            TC_FSM3_007: run_tc_007_two_frames();
            default: begin
                $display("ERROR: unsupported TESTCASE=%0d", TESTCASE);
                failed_case_count = failed_case_count + 1;
            end
        endcase
    end
endtask

task automatic print_summary;
    begin
        $display("INFO: total_cases=%0d passed=%0d failed=%0d",
            total_case_count, passed_case_count, failed_case_count);
    end
endtask

////////////////////////////////////////////////////////////////////////////////////
// Global monitor
////////////////////////////////////////////////////////////////////////////////////
always #5 clk = ~clk;

always @(posedge clk) begin
    cycle_count = cycle_count + 1;
    #1;

    if (phase == PHASE_RESET || phase == PHASE_IDLE || phase == PHASE_DRIVE || phase == PHASE_CAPTURE) begin
        if (has_unknown_1(tx_iq_ivalid)) begin
            record_fail("tx_iq_ivalid contains X/Z");
        end
        if (has_unknown_32(tx_iq_idata) && tx_iq_ivalid) begin
            record_fail("tx_iq_idata contains X/Z when tx_iq_ivalid is high");
        end
        if (has_unknown_1(phy_tx_done)) begin
            record_fail("phy_tx_done contains X/Z");
        end
        if (has_unknown_1(cp_oready)) begin
            record_fail("cp_oready contains X/Z");
        end
        if (has_unknown_1(pkt_oready)) begin
            record_fail("pkt_oready contains X/Z");
        end
        if (has_unknown_3(dut.FSM3_curr_state)) begin
            record_fail("FSM3_curr_state contains X/Z");
        end
    end

    if (pkt_olast && !pkt_ovalid) begin
        record_fail("pkt_olast asserted while pkt_ovalid is low");
    end

    if (phase == PHASE_RESET && arest) begin
        if (tx_iq_ivalid !== 1'b0) begin
            record_fail("tx_iq_ivalid must stay 0 during reset");
        end
        if (cp_oready !== 1'b0) begin
            record_fail("cp_oready must stay 0 during reset");
        end
        if (pkt_oready !== 1'b0) begin
            record_fail("pkt_oready must stay 0 during reset");
        end
    end

    if (phase == PHASE_IDLE) begin
        if (tx_iq_ivalid !== 1'b0) begin
            record_fail("tx_iq_ivalid must stay 0 during idle phase");
        end
        if (cp_oready !== 1'b0) begin
            record_fail("cp_oready must stay 0 during idle phase");
        end
        if (pkt_oready !== 1'b0) begin
            record_fail("pkt_oready must stay 0 during idle phase");
        end
    end

    case (dut.FSM3_curr_state)
        FSM3_IDLE,
        FSM3_L_STF,
        FSM3_L_LTF: begin
            if (cp_oready !== 1'b0) begin
                record_fail("cp_oready must be 0 outside CP_DATA");
            end
            if (pkt_oready !== 1'b0) begin
                record_fail("pkt_oready must be 0 outside PKT_DATA");
            end
        end
        FSM3_CP_DATA: begin
            if (pkt_oready !== 1'b0) begin
                record_fail("pkt_oready must be 0 in CP_DATA");
            end
            if (cp_oready !== tx_iq_iready) begin
                record_fail("cp_oready must track tx_iq_iready in CP_DATA");
            end
        end
        FSM3_PKT_DATA: begin
            if (cp_oready !== 1'b0) begin
                record_fail("cp_oready must be 0 in PKT_DATA");
            end
            if (pkt_oready !== tx_iq_iready) begin
                record_fail("pkt_oready must track tx_iq_iready in PKT_DATA");
            end
        end
        default: begin
            record_fail("FSM3_curr_state is illegal");
        end
    endcase

    if (enable_freeze_check && !arest && !tx_iq_iready && freeze_prev_valid) begin
        if (dut.FSM3_curr_state !== freeze_prev_state) begin
            record_fail("FSM3 state changed while tx_iq_iready is low");
        end
        if (dut.tx_iq_cnt !== freeze_prev_cnt) begin
            record_fail("tx_iq_cnt changed while tx_iq_iready is low");
        end
    end

    if (arest) begin
        freeze_prev_valid = 1'b0;
    end else begin
        freeze_prev_valid = 1'b1;
        freeze_prev_state = dut.FSM3_curr_state;
        freeze_prev_cnt = dut.tx_iq_cnt;
    end
end

initial begin
    tb_init();

    $dumpfile("tx_fsm3_rf_out_tb.vcd");
    $dumpvars(0, tx_fsm3_rf_out_tb);

    run_selected_cases();
    print_summary();

    $finish;
end

endmodule
