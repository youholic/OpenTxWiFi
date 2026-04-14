`timescale 1ns / 1ps

module tx_fsm2_mod_ifft_tb;

parameter integer TESTCASE = 0;

reg         clk;
reg         arest;
reg  [3:0]  mcs;

reg         enc_ovalid;
reg  [1:0]  enc_odata;
reg         enc_olast;
wire        enc_oready;

reg  [7:0]  pkt_space;
reg         pkt_iready;
wire        pkt_ivalid;
wire        pkt_ilast;

reg  [5:0]  cp_space;
reg         cp_iready;
wire        cp_ivalid;
wire [31:0] pkt_cp_idata;

tx_fsm2_mod_ifft dut (
    .clk(clk),
    .arest(arest),
    .mcs(mcs),

    .enc_ovalid(enc_ovalid),
    .enc_odata(enc_odata),
    .enc_olast(enc_olast),
    .enc_oready(enc_oready),

    .pkt_space(pkt_space),
    .pkt_iready(pkt_iready),
    .pkt_ivalid(pkt_ivalid),
    .pkt_ilast(pkt_ilast),

    .cp_space(cp_space),
    .cp_iready(cp_iready),
    .cp_ivalid(cp_ivalid),
    .pkt_cp_idata(pkt_cp_idata)
);

integer cycle_count;
integer total_case_count;
integer passed_case_count;
integer failed_case_count;
integer current_case_fail_count;
integer current_case_id;

localparam integer TC_FSM2_001 = 1;
localparam integer TC_FSM2_002 = 2;
localparam integer TC_FSM2_003 = 3;
localparam integer TC_FSM2_004 = 4;
localparam integer TC_FSM2_005 = 5;
localparam integer TC_FSM2_006 = 6;

localparam integer PHASE_NONE = 0;
localparam integer PHASE_RESET = 1;
localparam integer PHASE_IDLE = 2;
localparam integer PHASE_DRIVE = 3;
localparam integer PHASE_CAPTURE = 4;
localparam integer PHASE_DONE = 5;

localparam integer FSM2_PUNC_INTERLV = 0;
localparam integer FSM2_PILOT_DC_SB = 1;
localparam integer FSM2_MOD_IFFT_INPUT = 2;
localparam integer FSM2_RESET = 3;

localparam integer BP_NONE = 0;
localparam integer BP_PKT = 1;
localparam integer BP_CP = 2;

localparam integer ENC_STREAM_SLOTS = 4;
localparam integer ENC_STREAM_STRIDE = 1024;
localparam integer OUT_STREAM_SLOTS = 4;
localparam integer OUT_STREAM_STRIDE = 4096;

integer phase;
reg [8*64-1:0] current_case_name;

reg [1:0]  enc_stream_mem [0:(ENC_STREAM_SLOTS * ENC_STREAM_STRIDE)-1];
reg [31:0] pkt_stream_mem [0:(OUT_STREAM_SLOTS * OUT_STREAM_STRIDE)-1];
reg [31:0] cp_stream_mem  [0:(OUT_STREAM_SLOTS * OUT_STREAM_STRIDE)-1];

reg enable_pause_freeze_check;
reg prev_valid;
reg [1:0] prev_state;
reg [7:0] prev_dbps_cnt;
reg       prev_enc_pos;

//////////////////////////////////////////////////////////////////////////
// Pure helpers
//////////////////////////////////////////////////////////////////////////
function has_unknown_1;
    input value;
    begin
        has_unknown_1 = (value !== 1'b0) && (value !== 1'b1);
    end
endfunction

function has_unknown_2;
    input [1:0] value;
    begin
        has_unknown_2 = (^value === 1'bx);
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
            TC_FSM2_001: testcase_name = "TC-FSM2-001 reset and idle behavior";
            TC_FSM2_002: testcase_name = "TC-FSM2-002 single symbol basic send";
            TC_FSM2_003: testcase_name = "TC-FSM2-003 multi-symbol send";
            TC_FSM2_004: testcase_name = "TC-FSM2-004 fifo space backpressure";
            TC_FSM2_005: testcase_name = "TC-FSM2-005 enc_olast frame tail";
            TC_FSM2_006: testcase_name = "TC-FSM2-006 first symbol and mcs switch";
            default: testcase_name = "TC-FSM2-UNKNOWN";
        endcase
    end
endfunction

function [7:0] mcs_to_ndbps;
    input [3:0] mcs_code;
    begin
        case (mcs_code)
            4'b1011: mcs_to_ndbps = 8'd24;
            4'b1111: mcs_to_ndbps = 8'd36;
            4'b1010: mcs_to_ndbps = 8'd48;
            4'b1110: mcs_to_ndbps = 8'd72;
            4'b1001: mcs_to_ndbps = 8'd96;
            4'b1101: mcs_to_ndbps = 8'd144;
            4'b1000: mcs_to_ndbps = 8'd192;
            4'b1100: mcs_to_ndbps = 8'd216;
            default: mcs_to_ndbps = 8'd24;
        endcase
    end
endfunction

function [2:0] mcs_to_nbpsc;
    input [3:0] mcs_code;
    begin
        case (mcs_code)
            4'b1011: mcs_to_nbpsc = 3'd1;
            4'b1111: mcs_to_nbpsc = 3'd1;
            4'b1010: mcs_to_nbpsc = 3'd2;
            4'b1110: mcs_to_nbpsc = 3'd2;
            4'b1001: mcs_to_nbpsc = 3'd4;
            4'b1101: mcs_to_nbpsc = 3'd4;
            4'b1000: mcs_to_nbpsc = 3'd6;
            4'b1100: mcs_to_nbpsc = 3'd6;
            default: mcs_to_nbpsc = 3'd1;
        endcase
    end
endfunction

function [1:0] get_enc_word;
    input integer slot;
    input integer idx;
    integer flat_idx;
    begin
        if (slot < 0 || slot >= ENC_STREAM_SLOTS || idx < 0 || idx >= ENC_STREAM_STRIDE) begin
            get_enc_word = 2'bxx;
        end else begin
            flat_idx = slot * ENC_STREAM_STRIDE + idx;
            get_enc_word = enc_stream_mem[flat_idx];
        end
    end
endfunction

function [31:0] get_pkt_word;
    input integer slot;
    input integer idx;
    integer flat_idx;
    begin
        if (slot < 0 || slot >= OUT_STREAM_SLOTS || idx < 0 || idx >= OUT_STREAM_STRIDE) begin
            get_pkt_word = 32'hxxxx_xxxx;
        end else begin
            flat_idx = slot * OUT_STREAM_STRIDE + idx;
            get_pkt_word = pkt_stream_mem[flat_idx];
        end
    end
endfunction

function [31:0] get_cp_word;
    input integer slot;
    input integer idx;
    integer flat_idx;
    begin
        if (slot < 0 || slot >= OUT_STREAM_SLOTS || idx < 0 || idx >= OUT_STREAM_STRIDE) begin
            get_cp_word = 32'hxxxx_xxxx;
        end else begin
            flat_idx = slot * OUT_STREAM_STRIDE + idx;
            get_cp_word = cp_stream_mem[flat_idx];
        end
    end
endfunction

///////////////////////////////////////////////////////////////////////////////
// Infrastructure helpers
///////////////////////////////////////////////////////////////////////////////
task automatic record_fail;
    input [8*140-1:0] msg;
    begin
        current_case_fail_count = current_case_fail_count + 1;
        $display("FAIL: testcase=%0d cycle=%0d %0s", current_case_id, cycle_count, msg);
    end
endtask

task automatic clear_enc_stream_mem;
    integer idx;
    begin
        for (idx = 0; idx < ENC_STREAM_SLOTS * ENC_STREAM_STRIDE; idx = idx + 1) begin
            enc_stream_mem[idx] = 2'b00;
        end
    end
endtask

task automatic clear_output_stream_mem;
    integer idx;
    begin
        for (idx = 0; idx < OUT_STREAM_SLOTS * OUT_STREAM_STRIDE; idx = idx + 1) begin
            pkt_stream_mem[idx] = 32'h0000_0000;
            cp_stream_mem[idx] = 32'h0000_0000;
        end
    end
endtask

task automatic store_pkt_word;
    input integer slot;
    input integer idx;
    input [31:0] value;
    integer flat_idx;
    begin
        if (slot < 0 || slot >= OUT_STREAM_SLOTS || idx < 0 || idx >= OUT_STREAM_STRIDE) begin
            record_fail("store_pkt_word got invalid slot/index");
        end else begin
            flat_idx = slot * OUT_STREAM_STRIDE + idx;
            pkt_stream_mem[flat_idx] = value;
        end
    end
endtask

task automatic store_cp_word;
    input integer slot;
    input integer idx;
    input [31:0] value;
    integer flat_idx;
    begin
        if (slot < 0 || slot >= OUT_STREAM_SLOTS || idx < 0 || idx >= OUT_STREAM_STRIDE) begin
            record_fail("store_cp_word got invalid slot/index");
        end else begin
            flat_idx = slot * OUT_STREAM_STRIDE + idx;
            cp_stream_mem[flat_idx] = value;
        end
    end
endtask

task automatic clear_prev_snapshot;
    begin
        prev_valid = 1'b0;
        prev_state = 2'd0;
        prev_dbps_cnt = 8'd0;
        prev_enc_pos = 1'b0;
    end
endtask

task automatic tb_init;
    begin
        clk = 1'b0;
        arest = 1'b1;
        mcs = 4'd0;

        enc_ovalid = 1'b0;
        enc_odata = 2'b00;
        enc_olast = 1'b0;

        pkt_space = 8'd80;
        pkt_iready = 1'b1;
        cp_space = 6'd20;
        cp_iready = 1'b1;

        cycle_count = 0;
        total_case_count = 0;
        passed_case_count = 0;
        failed_case_count = 0;
        current_case_fail_count = 0;
        current_case_id = 0;

        phase = PHASE_NONE;
        current_case_name = "";

        enable_pause_freeze_check = 1'b0;
        clear_prev_snapshot();
        clear_enc_stream_mem();
        clear_output_stream_mem();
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
        mcs = 4'd0;
        enc_ovalid = 1'b0;
        enc_odata = 2'b00;
        enc_olast = 1'b0;
        pkt_space = 8'd80;
        pkt_iready = 1'b1;
        cp_space = 6'd20;
        cp_iready = 1'b1;

        phase = PHASE_NONE;
        enable_pause_freeze_check = 1'b0;
        clear_prev_snapshot();
        clear_enc_stream_mem();
        clear_output_stream_mem();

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
        enc_ovalid = 1'b0;
        enc_odata = 2'b00;
        enc_olast = 1'b0;
        pkt_space = 8'd80;
        cp_space = 6'd20;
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
        enc_ovalid = 1'b0;
        enc_odata = 2'b00;
        enc_olast = 1'b0;
        pkt_space = 8'd80;
        cp_space = 6'd20;

        for (idx = 0; idx < idle_cycles; idx = idx + 1) begin
            @(posedge clk);
        end
    end
endtask

task automatic load_enc_stream_pattern;
    input integer slot;
    input integer count;
    input integer pattern_id;
    integer idx;
    integer flat_idx;
    reg [1:0] value;
    begin
        if (slot < 0 || slot >= ENC_STREAM_SLOTS || count < 0 || count > ENC_STREAM_STRIDE) begin
            record_fail("load_enc_stream_pattern got invalid slot or count");
        end else begin
            for (idx = 0; idx < count; idx = idx + 1) begin
                case (pattern_id)
                    0: value = idx[1:0];
                    1: value = {idx[0] ^ idx[1], ~idx[0]};
                    2: value = {idx[2] ^ idx[0], idx[1]};
                    3: value = {(idx[3] ^ idx[1]), (idx[2] ^ idx[0])};
                    default: value = {idx[0], idx[1]};
                endcase
                flat_idx = slot * ENC_STREAM_STRIDE + idx;
                enc_stream_mem[flat_idx] = value;
            end
        end
    end
endtask

task automatic drive_enc_stream;
    input integer stream_slot;
    input integer stream_count;

    input integer bp_mode0;
    input integer bp_pos0;
    input integer bp_cycles0;

    input integer bp_mode1;
    input integer bp_pos1;
    input integer bp_cycles1;

    output integer enc_handshake_count;
    output integer rate0_violation_count;
    output integer rate1_violation_count;

    integer idx;
    integer iter_count;
    integer bp_hold_cycles;
    integer bp_hold_mode;
    reg bp_done0;
    reg bp_done1;
    reg hit_bp0;
    reg hit_bp1;
    begin
        idx = 0;
        iter_count = 0;
        bp_hold_cycles = 0;
        bp_hold_mode = BP_NONE;
        bp_done0 = 1'b0;
        bp_done1 = 1'b0;

        enc_handshake_count = 0;
        rate0_violation_count = 0;
        rate1_violation_count = 0;

        phase = PHASE_DRIVE;
        arest = 1'b0;
        pkt_space = 8'd80;
        cp_space = 6'd20;

        while (idx < stream_count) begin
            @(negedge clk);

            hit_bp0 = (bp_mode0 != BP_NONE) && (bp_pos0 >= 0)
                && (enc_handshake_count == bp_pos0) && !bp_done0;
            hit_bp1 = (bp_mode1 != BP_NONE) && (bp_pos1 >= 0)
                && (enc_handshake_count == bp_pos1) && !bp_done1;

            if (bp_hold_cycles > 0) begin
                if (bp_hold_mode == BP_PKT) begin
                    pkt_space = 8'd63;
                    cp_space = 6'd20;
                end else if (bp_hold_mode == BP_CP) begin
                    pkt_space = 8'd80;
                    cp_space = 6'd15;
                end else begin
                    pkt_space = 8'd80;
                    cp_space = 6'd20;
                end
                bp_hold_cycles = bp_hold_cycles - 1;
            end else if (hit_bp0 && bp_cycles0 > 0) begin
                bp_hold_mode = bp_mode0;
                bp_hold_cycles = bp_cycles0 - 1;
                bp_done0 = 1'b1;
                if (bp_mode0 == BP_PKT) begin
                    pkt_space = 8'd63;
                    cp_space = 6'd20;
                end else if (bp_mode0 == BP_CP) begin
                    pkt_space = 8'd80;
                    cp_space = 6'd15;
                end
            end else if (hit_bp1 && bp_cycles1 > 0) begin
                bp_hold_mode = bp_mode1;
                bp_hold_cycles = bp_cycles1 - 1;
                bp_done1 = 1'b1;
                if (bp_mode1 == BP_PKT) begin
                    pkt_space = 8'd63;
                    cp_space = 6'd20;
                end else if (bp_mode1 == BP_CP) begin
                    pkt_space = 8'd80;
                    cp_space = 6'd15;
                end
            end else begin
                bp_hold_mode = BP_NONE;
                pkt_space = 8'd80;
                cp_space = 6'd20;
            end

            enc_ovalid = 1'b1;
            enc_odata = get_enc_word(stream_slot, idx);
            enc_olast = (idx == stream_count - 1);

            @(posedge clk);
            #1;
            iter_count = iter_count + 1;

            if (enc_ovalid && enc_oready) begin
                if (enc_handshake_count < 24) begin
                    if (dut.dbps_size != 8'd24) begin
                        rate0_violation_count = rate0_violation_count + 1;
                    end
                end else begin
                    if (dut.dbps_size != mcs_to_ndbps(mcs)) begin
                        rate1_violation_count = rate1_violation_count + 1;
                    end
                end

                idx = idx + 1;
                enc_handshake_count = enc_handshake_count + 1;
            end

            if (iter_count > 200000) begin
                record_fail("drive_enc_stream watchdog timeout");
                idx = stream_count;
            end
        end

        @(negedge clk);
        enc_ovalid = 1'b0;
        enc_odata = 2'b00;
        enc_olast = 1'b0;
        pkt_space = 8'd80;
        cp_space = 6'd20;
    end
endtask

task automatic capture_pkt_cp_stream;
    input integer pkt_slot;
    input integer cp_slot;
    input integer timeout_cycles;

    output integer pkt_valid_count;
    output integer cp_valid_count;
    output integer pkt_ilast_count;
    output integer pkt_ilast_position;
    output integer ifft_sync_count;

    integer idx;
    integer done;
    begin : capture_block
        pkt_valid_count = 0;
        cp_valid_count = 0;
        pkt_ilast_count = 0;
        pkt_ilast_position = -1;
        ifft_sync_count = 0;
        done = 0;

        phase = PHASE_CAPTURE;

        begin : capture_loop
            for (idx = 0; idx < timeout_cycles; idx = idx + 1) begin
                @(posedge clk);
                #1;

                if (dut.ifft_o_sync) begin
                    ifft_sync_count = ifft_sync_count + 1;
                end

                if (pkt_ivalid) begin
                    store_pkt_word(pkt_slot, pkt_valid_count, pkt_cp_idata);
                    pkt_valid_count = pkt_valid_count + 1;
                    if (pkt_valid_count >= OUT_STREAM_STRIDE) begin
                        record_fail("capture_pkt_cp_stream pkt buffer overflow");
                        done = 1;
                    end
                end

                if (cp_ivalid) begin
                    store_cp_word(cp_slot, cp_valid_count, pkt_cp_idata);
                    cp_valid_count = cp_valid_count + 1;
                    if (cp_valid_count >= OUT_STREAM_STRIDE) begin
                        record_fail("capture_pkt_cp_stream cp buffer overflow");
                        done = 1;
                    end
                end

                if (pkt_ivalid && pkt_ilast) begin
                    pkt_ilast_count = pkt_ilast_count + 1;
                    pkt_ilast_position = pkt_valid_count - 1;
                    done = 1;
                end

                if (done) begin
                    disable capture_loop;
                end
            end
        end
        
        if (pkt_ilast_count == 0) begin
            record_fail("capture_pkt_cp_stream timed out before pkt_ilast");
        end

        phase = PHASE_NONE;
    end
endtask

////////////////////////////////////////////////////////////////////////////////////
// Check layer
////////////////////////////////////////////////////////////////////////////////////
task automatic check_handshake_count;
    input integer actual_count;
    input integer expected_count;
    begin
        if (actual_count != expected_count) begin
            $display("INFO: testcase=%0d expected_handshake=%0d actual_handshake=%0d",
                current_case_id, expected_count, actual_count);
            record_fail("enc handshake count mismatch");
        end
    end
endtask

task automatic check_symbol_lengths;
    input integer expected_symbol_count;
    input integer pkt_valid_count;
    input integer cp_valid_count;
    input integer pkt_ilast_count;
    input integer ifft_sync_count;
    input integer pkt_ilast_position;

    integer expected_pkt_count;
    integer expected_cp_count;
    begin
        expected_pkt_count = expected_symbol_count * 64;
        expected_cp_count = expected_symbol_count * 16;

        if (pkt_valid_count != expected_pkt_count) begin
            $display("INFO: testcase=%0d expected_pkt=%0d actual_pkt=%0d",
                current_case_id, expected_pkt_count, pkt_valid_count);
            record_fail("pkt_valid_count mismatch");
        end

        if (cp_valid_count != expected_cp_count) begin
            $display("INFO: testcase=%0d expected_cp=%0d actual_cp=%0d",
                current_case_id, expected_cp_count, cp_valid_count);
            record_fail("cp_valid_count mismatch");
        end

        if (pkt_ilast_count != 1) begin
            $display("INFO: testcase=%0d pkt_ilast_count=%0d", current_case_id, pkt_ilast_count);
            record_fail("pkt_ilast must assert exactly once");
        end

        if (ifft_sync_count != expected_symbol_count) begin
            $display("INFO: testcase=%0d expected_sync=%0d actual_sync=%0d",
                current_case_id, expected_symbol_count, ifft_sync_count);
            record_fail("ifft_o_sync count mismatch");
        end

        if (pkt_ilast_position != expected_pkt_count - 1) begin
            $display("INFO: testcase=%0d expected_ilast_pos=%0d actual_ilast_pos=%0d",
                current_case_id, expected_pkt_count - 1, pkt_ilast_position);
            record_fail("pkt_ilast position mismatch");
        end
    end
endtask

task automatic check_rate_switch;
    input integer rate0_violation_count;
    input integer rate1_violation_count;
    begin
        if (rate0_violation_count != 0) begin
            $display("INFO: testcase=%0d rate0_violation_count=%0d",
                current_case_id, rate0_violation_count);
            record_fail("first symbol dbps_size is not fixed 24");
        end

        if (rate1_violation_count != 0) begin
            $display("INFO: testcase=%0d rate1_violation_count=%0d",
                current_case_id, rate1_violation_count);
            record_fail("post-first-symbol dbps_size mismatch");
        end
    end
endtask

task automatic compare_pkt_streams_exact;
    input integer slot_a;
    input integer slot_b;
    input integer sample_count;
    input [8*120-1:0] compare_name;
    integer idx;
    reg mismatch_found;
    begin
        mismatch_found = 1'b0;
        for (idx = 0; idx < sample_count; idx = idx + 1) begin
            if (get_pkt_word(slot_a, idx) !== get_pkt_word(slot_b, idx)) begin
                mismatch_found = 1'b1;
            end
        end

        if (mismatch_found) begin
            record_fail(compare_name);
        end
    end
endtask

task automatic compare_cp_streams_exact;
    input integer slot_a;
    input integer slot_b;
    input integer sample_count;
    input [8*120-1:0] compare_name;
    integer idx;
    reg mismatch_found;
    begin
        mismatch_found = 1'b0;
        for (idx = 0; idx < sample_count; idx = idx + 1) begin
            if (get_cp_word(slot_a, idx) !== get_cp_word(slot_b, idx)) begin
                mismatch_found = 1'b1;
            end
        end

        if (mismatch_found) begin
            record_fail(compare_name);
        end
    end
endtask

task automatic check_last_symbol_capture;
    input integer expected_last_sym_idx;
    begin
        if (dut.last_sym_captured !== 1'b1) begin
            record_fail("last_sym_captured must be 1 after frame tail");
        end
        if (dut.last_sym_idx !== expected_last_sym_idx) begin
            $display("INFO: testcase=%0d expected_last_sym_idx=%0d actual_last_sym_idx=%0d",
                current_case_id, expected_last_sym_idx, dut.last_sym_idx);
            record_fail("last_sym_idx mismatch");
        end
    end
endtask

task automatic log_case_metrics;
    input [3:0] log_mcs;
    input integer in_count;
    input integer hs_count;
    input integer pkt_count;
    input integer cp_count;
    input integer ilast_count;
    input integer sync_count;
    begin
        $display("INFO: testcase=%0d mcs=0x%0h in_count=%0d hs=%0d pkt=%0d cp=%0d ilast=%0d sync=%0d",
            current_case_id, log_mcs, in_count, hs_count, pkt_count, cp_count, ilast_count, sync_count);
    end
endtask

////////////////////////////////////////////////////////////////////////////////////
// Testcases
////////////////////////////////////////////////////////////////////////////////////
task automatic run_tc_001_reset_idle;
    begin
        start_case(TC_FSM2_001);
        apply_reset_cycles(12);
        hold_idle_cycles(24);

        if (dut.FSM2_curr_state !== FSM2_PUNC_INTERLV) begin
            record_fail("FSM2 must stay in PUNC_INTERLV after reset and idle");
        end
        if (pkt_ivalid !== 1'b0) begin
            record_fail("pkt_ivalid must stay 0 during idle");
        end
        if (cp_ivalid !== 1'b0) begin
            record_fail("cp_ivalid must stay 0 during idle");
        end

        finish_case();
    end
endtask

task automatic run_tc_002_single_symbol;
    integer hs_count;
    integer rate0_vio;
    integer rate1_vio;
    integer pkt_count;
    integer cp_count;
    integer ilast_count;
    integer ilast_pos;
    integer sync_count;
    begin
        start_case(TC_FSM2_002);
        apply_reset_cycles(12);
        hold_idle_cycles(8);

        mcs = 4'b1001;
        load_enc_stream_pattern(0, 24, 0);

        fork
            drive_enc_stream(0, 24, BP_NONE, -1, 0, BP_NONE, -1, 0,
                hs_count, rate0_vio, rate1_vio);
            capture_pkt_cp_stream(0, 0, 120000,
                pkt_count, cp_count, ilast_count, ilast_pos, sync_count);
        join

        check_handshake_count(hs_count, 24);
        check_rate_switch(rate0_vio, rate1_vio);
        check_symbol_lengths(1, pkt_count, cp_count, ilast_count, sync_count, ilast_pos);

        log_case_metrics(mcs, 24, hs_count, pkt_count, cp_count, ilast_count, sync_count);
        finish_case();
    end
endtask

task automatic run_tc_003_multi_symbol;
    integer hs_count;
    integer rate0_vio;
    integer rate1_vio;
    integer pkt_count;
    integer cp_count;
    integer ilast_count;
    integer ilast_pos;
    integer sync_count;
    integer in_count;
    begin
        start_case(TC_FSM2_003);
        apply_reset_cycles(12);
        hold_idle_cycles(8);

        mcs = 4'b1001;
        in_count = 24 + 96 + 96;
        load_enc_stream_pattern(0, in_count, 1);

        fork
            drive_enc_stream(0, in_count, BP_NONE, -1, 0, BP_NONE, -1, 0,
                hs_count, rate0_vio, rate1_vio);
            capture_pkt_cp_stream(0, 0, 200000,
                pkt_count, cp_count, ilast_count, ilast_pos, sync_count);
        join

        check_handshake_count(hs_count, in_count);
        check_rate_switch(rate0_vio, rate1_vio);
        check_symbol_lengths(3, pkt_count, cp_count, ilast_count, sync_count, ilast_pos);

        log_case_metrics(mcs, in_count, hs_count, pkt_count, cp_count, ilast_count, sync_count);
        finish_case();
    end
endtask

task automatic run_tc_004_fifo_backpressure;
    integer hs_base;
    integer rate0_base;
    integer rate1_base;
    integer pkt_base;
    integer cp_base;
    integer ilast_base;
    integer ilast_pos_base;
    integer sync_base;

    integer hs_bp;
    integer rate0_bp;
    integer rate1_bp;
    integer pkt_bp;
    integer cp_bp;
    integer ilast_bp;
    integer ilast_pos_bp;
    integer sync_bp;

    integer in_count;
    begin
        start_case(TC_FSM2_004);

        mcs = 4'b1001;
        in_count = 24 + 96;

        apply_reset_cycles(12);
        hold_idle_cycles(8);
        load_enc_stream_pattern(0, in_count, 2);

        fork
            drive_enc_stream(0, in_count, BP_NONE, -1, 0, BP_NONE, -1, 0,
                hs_base, rate0_base, rate1_base);
            capture_pkt_cp_stream(0, 0, 200000,
                pkt_base, cp_base, ilast_base, ilast_pos_base, sync_base);
        join

        check_handshake_count(hs_base, in_count);
        check_rate_switch(rate0_base, rate1_base);
        check_symbol_lengths(2, pkt_base, cp_base, ilast_base, sync_base, ilast_pos_base);

        apply_reset_cycles(12);
        hold_idle_cycles(8);
        load_enc_stream_pattern(0, in_count, 2);
        enable_pause_freeze_check = 1'b1;

        fork
            drive_enc_stream(0, in_count,
                BP_PKT, 10, 8,
                BP_CP, 70, 6,
                hs_bp, rate0_bp, rate1_bp);
            capture_pkt_cp_stream(1, 1, 220000,
                pkt_bp, cp_bp, ilast_bp, ilast_pos_bp, sync_bp);
        join

        enable_pause_freeze_check = 1'b0;

        check_handshake_count(hs_bp, in_count);
        check_rate_switch(rate0_bp, rate1_bp);
        check_symbol_lengths(2, pkt_bp, cp_bp, ilast_bp, sync_bp, ilast_pos_bp);

        if (pkt_base != pkt_bp || cp_base != cp_bp) begin
            record_fail("backpressure changed output stream length");
        end

        compare_pkt_streams_exact(0, 1, pkt_base,
            "backpressure pkt stream must match baseline");
        compare_cp_streams_exact(0, 1, cp_base,
            "backpressure cp stream must match baseline");

        log_case_metrics(mcs, in_count, hs_bp, pkt_bp, cp_bp, ilast_bp, sync_bp);
        finish_case();
    end
endtask

task automatic run_tc_005_enc_olast_tail;
    integer hs_count;
    integer rate0_vio;
    integer rate1_vio;
    integer pkt_count;
    integer cp_count;
    integer ilast_count;
    integer ilast_pos;
    integer sync_count;
    integer in_count;
    begin
        start_case(TC_FSM2_005);
        apply_reset_cycles(12);
        hold_idle_cycles(8);

        mcs = 4'b1111;
        in_count = 24 + 36 + 36;
        load_enc_stream_pattern(0, in_count, 3);

        fork
            drive_enc_stream(0, in_count, BP_NONE, -1, 0, BP_NONE, -1, 0,
                hs_count, rate0_vio, rate1_vio);
            capture_pkt_cp_stream(0, 0, 200000,
                pkt_count, cp_count, ilast_count, ilast_pos, sync_count);
        join

        check_handshake_count(hs_count, in_count);
        check_rate_switch(rate0_vio, rate1_vio);
        check_symbol_lengths(3, pkt_count, cp_count, ilast_count, sync_count, ilast_pos);
        check_last_symbol_capture(2);

        if (dut.enc_olast_reg !== 1'b1) begin
            record_fail("enc_olast_reg must latch to 1 at frame tail");
        end

        log_case_metrics(mcs, in_count, hs_count, pkt_count, cp_count, ilast_count, sync_count);
        finish_case();
    end
endtask

task automatic run_tc_006_rate_switch;
    integer hs_count;
    integer rate0_vio;
    integer rate1_vio;
    integer pkt_count;
    integer cp_count;
    integer ilast_count;
    integer ilast_pos;
    integer sync_count;
    integer in_count;
    begin
        start_case(TC_FSM2_006);
        apply_reset_cycles(12);
        hold_idle_cycles(8);

        mcs = 4'b1001;
        in_count = 24 + mcs_to_ndbps(mcs);
        load_enc_stream_pattern(0, in_count, 1);

        fork
            drive_enc_stream(0, in_count, BP_NONE, -1, 0, BP_NONE, -1, 0,
                hs_count, rate0_vio, rate1_vio);
            capture_pkt_cp_stream(0, 0, 200000,
                pkt_count, cp_count, ilast_count, ilast_pos, sync_count);
        join

        check_handshake_count(hs_count, in_count);
        check_rate_switch(rate0_vio, rate1_vio);
        check_symbol_lengths(2, pkt_count, cp_count, ilast_count, sync_count, ilast_pos);

        if (mcs_to_nbpsc(mcs) != dut.N_BPSC) begin
            record_fail("N_BPSC mismatch with selected mcs");
        end

        log_case_metrics(mcs, in_count, hs_count, pkt_count, cp_count, ilast_count, sync_count);
        finish_case();
    end
endtask

task automatic run_selected_cases;
    begin
        case (TESTCASE)
            0: begin
                run_tc_001_reset_idle();
                run_tc_002_single_symbol();
                run_tc_003_multi_symbol();
                run_tc_004_fifo_backpressure();
                run_tc_005_enc_olast_tail();
                run_tc_006_rate_switch();
            end
            TC_FSM2_001: run_tc_001_reset_idle();
            TC_FSM2_002: run_tc_002_single_symbol();
            TC_FSM2_003: run_tc_003_multi_symbol();
            TC_FSM2_004: run_tc_004_fifo_backpressure();
            TC_FSM2_005: run_tc_005_enc_olast_tail();
            TC_FSM2_006: run_tc_006_rate_switch();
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
        if (has_unknown_1(enc_oready)) begin
            record_fail("enc_oready contains X/Z");
        end
        if (has_unknown_1(pkt_ivalid)) begin
            record_fail("pkt_ivalid contains X/Z");
        end
        if (has_unknown_1(cp_ivalid)) begin
            record_fail("cp_ivalid contains X/Z");
        end
        if (has_unknown_1(pkt_ilast)) begin
            record_fail("pkt_ilast contains X/Z");
        end
        if (has_unknown_32(pkt_cp_idata)) begin
            if (pkt_ivalid || cp_ivalid) begin
                record_fail("pkt_cp_idata contains X/Z when output valid");
            end
        end
    end

    if (pkt_ilast && !pkt_ivalid) begin
        record_fail("pkt_ilast asserted while pkt_ivalid is low");
    end

    if (phase == PHASE_RESET && arest) begin
        if (pkt_ivalid !== 1'b0) begin
            record_fail("pkt_ivalid must stay 0 during reset");
        end
        if (cp_ivalid !== 1'b0) begin
            record_fail("cp_ivalid must stay 0 during reset");
        end
    end

    if (phase == PHASE_IDLE) begin
        if (pkt_ivalid !== 1'b0) begin
            record_fail("pkt_ivalid must stay 0 during idle");
        end
        if (cp_ivalid !== 1'b0) begin
            record_fail("cp_ivalid must stay 0 during idle");
        end
    end

    if (enable_pause_freeze_check && !arest && enc_ovalid && !enc_oready
            && dut.FSM2_curr_state == FSM2_PUNC_INTERLV && prev_valid
            && prev_state == FSM2_PUNC_INTERLV) begin
        if (dut.dbps_cnt !== prev_dbps_cnt) begin
            record_fail("dbps_cnt changed while fifo backpressure active");
        end
        if (dut.enc_pos !== prev_enc_pos) begin
            record_fail("enc_pos changed while fifo backpressure active");
        end
    end

    if (arest) begin
        prev_valid = 1'b0;
    end else begin
        prev_valid = 1'b1;
        prev_state = dut.FSM2_curr_state;
        prev_dbps_cnt = dut.dbps_cnt;
        prev_enc_pos = dut.enc_pos;
    end
end

initial begin
    tb_init();

    $dumpfile("tx_fsm2_mod_ifft_tb.vcd");
    $dumpvars(0, tx_fsm2_mod_ifft_tb);

    run_selected_cases();
    print_summary();

    $finish;
end

endmodule
