`timescale 1ns / 1ps

module tx_fsm1_bb_gen_tb;

parameter integer TESTCASE = 0;

reg         clk;
reg         arest;

reg         phy_tx_start;
reg  [3:0]  mcs;
reg  [6:0]  data_scram_seed;
reg  [63:0] bram_din;
wire [8:0]  bram_addr;

reg         enc_iready;
wire        enc_ivalid;
wire        enc_ilast;
wire [1:0]  enc_idata;

tx_fsm1_bb_gen dut (
    .clk(clk),
    .arest(arest),

    .phy_tx_start(phy_tx_start),
    .mcs(mcs),
    .data_scram_seed(data_scram_seed),
    .bram_din(bram_din),
    .bram_addr(bram_addr),

    .enc_iready(enc_iready),
    .enc_ivalid(enc_ivalid),
    .enc_ilast(enc_ilast),
    .enc_idata(enc_idata)
);

integer cycle_count;
integer total_case_count;
integer passed_case_count;
integer failed_case_count;
integer current_case_fail_count;
integer current_case_id;

localparam integer TC_FSM1_001 = 1;
localparam integer TC_FSM1_002 = 2;
localparam integer TC_FSM1_003 = 3;
localparam integer TC_FSM1_004 = 4;
localparam integer TC_FSM1_005 = 5;
localparam integer TC_FSM1_006 = 6;
localparam integer TC_FSM1_007 = 7;
localparam integer TC_FSM1_008 = 8;

localparam integer STREAM_SLOT_0 = 0;
localparam integer STREAM_SLOT_1 = 1;
localparam integer STREAM_SLOT_2 = 2;
localparam integer STREAM_SLOT_3 = 3;

localparam integer PHASE_NONE       = 0;
localparam integer PHASE_RESET      = 1;
localparam integer PHASE_IDLE       = 2;
localparam integer PHASE_WAIT_START = 3;
localparam integer PHASE_CAPTURE    = 4;
localparam integer PHASE_DONE       = 5;

localparam integer FSM1_IDLE      = 0;
localparam integer FSM1_L_SIG     = 1;
localparam integer FSM1_SERVICE   = 2;
localparam integer FSM1_PSDU_DATA = 3;
localparam integer FSM1_PSDU_CRC  = 4;
localparam integer FSM1_TAIL      = 5;
localparam integer FSM1_PAD       = 6;

localparam integer STATE_MASK_LSIG      = 32'h0000_0002;
localparam integer STATE_MASK_SERVICE   = 32'h0000_0004;
localparam integer STATE_MASK_PSDU_DATA = 32'h0000_0008;
localparam integer STATE_MASK_PSDU_CRC  = 32'h0000_0010;
localparam integer STATE_MASK_TAIL      = 32'h0000_0020;
localparam integer STATE_MASK_PAD       = 32'h0000_0040;
localparam integer STATE_MASK_REQUIRED  = 32'h0000_007e;

localparam integer STREAM_STRIDE = 65536;

integer phase;
reg [8*64-1:0] current_case_name;

reg [63:0] stim_data0 [0:511];
reg [63:0] stim_data1 [0:511];
reg [1:0]  stream_mem [0:262143];

reg [6:0]  stim_scram_seed;
reg [3:0]  stim_mcs;
reg [11:0] stim_length_bytes;
reg        stim_sel;
reg        stim_bram_sel;
reg        stim_bram_sel_q;
reg [8:0]  bram_addr_q;

reg        enable_pause_freeze_check;
reg        prev_valid;
reg [2:0]  prev_state;
reg [4:0]  prev_plcp_bit_cnt;
reg [3:0]  prev_service_bit_cnt;
reg [4:0]  prev_crc_bit_cnt;
reg [11:0] prev_psdu_bit_cnt;
reg [7:0]  prev_dbps_bit_cnt;
reg [8:0]  prev_bram_addr;

//////////////////////////////////////////////////////////////////////////
// Pure helpers: no timing control, no side effects.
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

function has_unknown_9;
    input [8:0] value;
    begin
        has_unknown_9 = (^value === 1'bx);
    end
endfunction

function [8*64-1:0] testcase_name;
    input integer case_id;
    begin
        case (case_id)
            TC_FSM1_001: testcase_name = "TC-FSM1-001 reset and idle behavior";
            TC_FSM1_002: testcase_name = "TC-FSM1-002 single frame basic path";
            TC_FSM1_003: testcase_name = "TC-FSM1-003 enc_iready backpressure";
            TC_FSM1_004: testcase_name = "TC-FSM1-004 cross 64-bit BRAM boundary";
            TC_FSM1_005: testcase_name = "TC-FSM1-005 non-multiple N_DBPS PAD";
            TC_FSM1_006: testcase_name = "TC-FSM1-006 near PAD boundary case";
            TC_FSM1_007: testcase_name = "TC-FSM1-007 two frames with reset between";
            TC_FSM1_008: testcase_name = "TC-FSM1-008 openwifi lightweight compare";
            default: testcase_name = "TC-FSM1-UNKNOWN";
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

function integer calc_data_bits_total;
    input integer length_bytes_with_crc;
    begin
        calc_data_bits_total = 16 + (length_bytes_with_crc * 8) + 6;
    end
endfunction

function integer calc_pad_bits;
    input integer length_bytes_with_crc;
    input [3:0] mcs_code;
    integer n_dbps;
    integer data_bits_total;
    begin
        n_dbps = mcs_to_ndbps(mcs_code);
        data_bits_total = calc_data_bits_total(length_bytes_with_crc);
        calc_pad_bits = (n_dbps - (data_bits_total % n_dbps)) % n_dbps;
    end
endfunction

function integer calc_expected_handshake_cycles;
    input integer length_bytes_with_crc;
    input [3:0] mcs_code;
    begin
        calc_expected_handshake_cycles = 24
            + calc_data_bits_total(length_bytes_with_crc)
            + calc_pad_bits(length_bytes_with_crc, mcs_code);
    end
endfunction

function integer calc_expected_payload_bits;
    input integer length_bytes_with_crc;
    integer payload_bits;
    begin
        payload_bits = (length_bytes_with_crc * 8) - 32;
        if (payload_bits < 0) begin
            calc_expected_payload_bits = 0;
        end else begin
            calc_expected_payload_bits = payload_bits;
        end
    end
endfunction

function integer calc_expected_psdu_addr_inc;
    input integer length_bytes_with_crc;
    integer payload_bits;
    begin
        payload_bits = calc_expected_payload_bits(length_bytes_with_crc);
        if (payload_bits <= 0) begin
            calc_expected_psdu_addr_inc = 0;
        end else begin
            calc_expected_psdu_addr_inc = payload_bits / 64;
        end
    end
endfunction

function integer calc_expected_bram_addr_max;
    input integer length_bytes_with_crc;
    begin
        calc_expected_bram_addr_max = 1 + calc_expected_psdu_addr_inc(length_bytes_with_crc);
    end
endfunction

function [63:0] build_lsig_word;
    input [3:0]  rate_code;
    input [11:0] length_bytes_with_crc;
    reg          parity_bit;
    begin
        parity_bit = ^{length_bytes_with_crc, 1'b0, rate_code};
        build_lsig_word = 64'd0;
        build_lsig_word[3:0]   = rate_code;
        build_lsig_word[4]     = 1'b0;
        build_lsig_word[16:5]  = length_bytes_with_crc;
        build_lsig_word[17]    = parity_bit;
        build_lsig_word[23:18] = 6'd0;
    end
endfunction

function [1:0] get_stream_bit;
    input integer stream_slot;
    input integer idx;
    integer flat_idx;
    begin
        if (stream_slot < 0 || stream_slot > 3 || idx < 0 || idx >= STREAM_STRIDE) begin
            get_stream_bit = 2'bxx;
        end else begin
            flat_idx = stream_slot * STREAM_STRIDE + idx;
            get_stream_bit = stream_mem[flat_idx];
        end
    end
endfunction

///////////////////////////////////////////////////////////////////////////////
// Infrastructure helpers: state reset, bookkeeping, and shared storage access.
///////////////////////////////////////////////////////////////////////////////
task automatic record_fail;
    input [8*120-1:0] msg;
    begin
        current_case_fail_count = current_case_fail_count + 1;
        $display("FAIL: testcase=%0d cycle=%0d %0s", current_case_id, cycle_count, msg);
    end
endtask

task automatic clear_stim_data;
    integer idx;
    begin
        for (idx = 0; idx < 512; idx = idx + 1) begin
            stim_data0[idx] = 64'h0000_0000_0000_0000;
            stim_data1[idx] = 64'h0000_0000_0000_0000;
        end
    end
endtask

task automatic clear_capture_stream;
    integer idx;
    begin
        for (idx = 0; idx < 262144; idx = idx + 1) begin
            stream_mem[idx] = 2'b00;
        end
    end
endtask

task automatic store_stream_bit;
    input integer stream_slot;
    input integer idx;
    input [1:0] value;
    integer flat_idx;
    begin
        if (stream_slot < 0 || stream_slot > 3 || idx < 0 || idx >= STREAM_STRIDE) begin
            record_fail("store_stream_bit got invalid stream slot or index");
        end else begin
            flat_idx = stream_slot * STREAM_STRIDE + idx;
            stream_mem[flat_idx] = value;
        end
    end
endtask

task automatic clear_prev_snapshot;
    begin
        prev_valid = 1'b0;
        prev_state = 3'd0;
        prev_plcp_bit_cnt = 5'd0;
        prev_service_bit_cnt = 4'd0;
        prev_crc_bit_cnt = 5'd0;
        prev_psdu_bit_cnt = 12'd0;
        prev_dbps_bit_cnt = 8'd0;
        prev_bram_addr = 9'd0;
    end
endtask

task automatic tb_init;
    begin
        clk = 1'b0;
        arest = 1'b1;
        phy_tx_start = 1'b0;
        mcs = 4'd0;
        data_scram_seed = 7'd0;
        enc_iready = 1'b1;

        cycle_count = 0;
        total_case_count = 0;
        passed_case_count = 0;
        failed_case_count = 0;
        current_case_fail_count = 0;
        current_case_id = 0;

        current_case_name = "";
        phase = PHASE_NONE;

        stim_scram_seed = 7'd0;
        stim_mcs = 4'd0;
        stim_length_bytes = 12'd0;
        stim_sel = 1'b0;
        stim_bram_sel = 1'b0;
        stim_bram_sel_q = 1'b0;
        bram_addr_q = 9'd0;

        enable_pause_freeze_check = 1'b0;
        clear_prev_snapshot();
        clear_stim_data();
        clear_capture_stream();
    end
endtask

task automatic start_case;
    input integer case_id;
    begin
        total_case_count = total_case_count + 1;
        current_case_id = case_id;
        current_case_name = testcase_name(case_id);
        current_case_fail_count = 0;
        phase = PHASE_NONE;

        arest = 1'b1;
        phy_tx_start = 1'b0;
        mcs = 4'd0;
        data_scram_seed = 7'd0;
        enc_iready = 1'b1;

        stim_scram_seed = 7'd0;
        stim_mcs = 4'd0;
        stim_length_bytes = 12'd0;
        stim_sel = 1'b0;
        stim_bram_sel = 1'b0;

        enable_pause_freeze_check = 1'b0;
        clear_prev_snapshot();
        clear_stim_data();
        clear_capture_stream();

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
// Stimulus setup helpers.
////////////////////////////////////////////////////////////////////////////////////
task automatic load_header_word;
    input integer bram_sel;
    input [3:0] rate_code;
    input [11:0] length_bytes_with_crc;
    begin
        if (bram_sel == 0) begin
            stim_data0[0] = build_lsig_word(rate_code, length_bytes_with_crc);
        end else begin
            stim_data1[0] = build_lsig_word(rate_code, length_bytes_with_crc);
        end
    end
endtask

task automatic load_psdu_words;
    input integer bram_sel;
    input integer base_addr;
    input [63:0] word0;
    input [63:0] word1;
    input [63:0] word2;
    input [63:0] word3;
    begin
        if (bram_sel == 0) begin
            stim_data0[base_addr + 0] = word0;
            stim_data0[base_addr + 1] = word1;
            stim_data0[base_addr + 2] = word2;
            stim_data0[base_addr + 3] = word3;
        end else begin
            stim_data1[base_addr + 0] = word0;
            stim_data1[base_addr + 1] = word1;
            stim_data1[base_addr + 2] = word2;
            stim_data1[base_addr + 3] = word3;
        end
    end
endtask

task automatic load_vector_pad_stim0;
    begin
        clear_stim_data();
        stim_scram_seed = 7'h5d;
        stim_mcs = 4'b1011;
        stim_length_bytes = 12'd19;
        stim_sel = 1'b0;

        load_header_word(0, stim_mcs, stim_length_bytes);
        load_psdu_words(0, 1,
            64'h0123_4567_89ab_cdef,
            64'h0011_2233_4455_6677,
            64'h89ab_cdef_0000_0000,
            64'h0000_0000_0000_0000
        );
    end
endtask

task automatic load_vector_min_pad_stim1;
    begin
        clear_stim_data();
        stim_scram_seed = 7'h2a;
        stim_mcs = 4'b1011;
        stim_length_bytes = 12'd18;
        stim_sel = 1'b1;

        load_header_word(1, stim_mcs, stim_length_bytes);
        load_psdu_words(1, 1,
            64'h55aa_0f0f_f0f0_a5a5,
            64'h0000_1020_3040_5060,
            64'h1357_9bdf_0000_0000,
            64'h0000_0000_0000_0000
        );
    end
endtask

task automatic load_vector_cross_boundary_stim0;
    begin
        clear_stim_data();
        stim_scram_seed = 7'h3e;
        stim_mcs = 4'b1011;
        stim_length_bytes = 12'd24;
        stim_sel = 1'b0;

        load_header_word(0, stim_mcs, stim_length_bytes);
        load_psdu_words(0, 1,
            64'h8000_0000_0000_0002,
            64'h7fff_ffff_ffff_ff02,
            64'h0123_4567_89ab_cdef,
            64'h0000_0000_0000_0000
        );
    end
endtask

task automatic load_vector_alt_stim1;
    begin
        clear_stim_data();
        stim_scram_seed = 7'h41;
        stim_mcs = 4'b1111;
        stim_length_bytes = 12'd20;
        stim_sel = 1'b1;

        load_header_word(1, stim_mcs, stim_length_bytes);
        load_psdu_words(1, 1,
            64'h0fed_cba9_8765_4321,
            64'h1111_2222_3333_4444,
            64'h0000_0000_0000_0000,
            64'h0000_0000_0000_0000
        );
    end
endtask

////////////////////////////////////////////////////////////////////////////////////
// Reset and idle helpers.
////////////////////////////////////////////////////////////////////////////////////
task automatic apply_reset_cycles;
    input integer reset_cycles;
    integer idx;
    begin
        arest = 1'b1;
        phy_tx_start = 1'b0;
        mcs = 4'd0;
        data_scram_seed = 7'd0;
        enc_iready = 1'b1;
        phase = PHASE_NONE;

        // Warm-up one reset edge before enabling reset-phase assertions.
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
        mcs = 4'd0;
        data_scram_seed = 7'd0;
        enc_iready = 1'b1;
        for (idx = 0; idx < idle_cycles; idx = idx + 1) begin
            @(posedge clk);
        end
    end
endtask

////////////////////////////////////////////////////////////////////////////////////
// BRAM model: 1-cycle read latency through q-registers.
////////////////////////////////////////////////////////////////////////////////////
always @(posedge clk) begin
    if (arest) begin
        stim_bram_sel_q <= 1'b0;
        bram_addr_q <= 9'd0;
    end else begin
        stim_bram_sel_q <= stim_bram_sel;
        bram_addr_q <= bram_addr;
    end
end

always @(*) begin
    case (stim_bram_sel_q)
        1'b0: bram_din = stim_data0[bram_addr_q];
        1'b1: bram_din = stim_data1[bram_addr_q];
        default: bram_din = 64'd0;
    endcase
end

////////////////////////////////////////////////////////////////////////////////////
// Drive/capture helpers.
////////////////////////////////////////////////////////////////////////////////////
task automatic pulse_phy_tx_start;
    begin
        @(negedge clk);
        phy_tx_start = 1'b1;
        @(negedge clk);
        phy_tx_start = 1'b0;
    end
endtask

task automatic drive_backpressure_pattern;
    input integer bp_position0;
    input integer bp_position1;
    input integer bp_cycles;
    integer handshake_count;
    integer bp_hold_cycles;
    integer iter_count;
    reg bp_done0;
    reg bp_done1;
    reg hit_bp0;
    reg hit_bp1;
    integer done;
    begin
        handshake_count = 0;
        bp_hold_cycles = 0;
        iter_count = 0;
        bp_done0 = 1'b0;
        bp_done1 = 1'b0;
        done = 0;

        stim_bram_sel = stim_sel;
        data_scram_seed = stim_scram_seed;
        mcs = stim_mcs;
        arest = 1'b0;
        enc_iready = 1'b1;
        phy_tx_start = 1'b0;

        pulse_phy_tx_start();

        while (!done) begin
            @(negedge clk);
            hit_bp0 = (bp_position0 >= 0) && (handshake_count == bp_position0) && !bp_done0;
            hit_bp1 = (bp_position1 >= 0) && (handshake_count == bp_position1) && !bp_done1;

            if (bp_hold_cycles > 0) begin
                enc_iready = 1'b0;
                bp_hold_cycles = bp_hold_cycles - 1;
            end else if ((bp_cycles > 0) && (hit_bp0 || hit_bp1)) begin
                enc_iready = 1'b0;
                bp_hold_cycles = bp_cycles - 1;
                if (hit_bp0) begin
                    bp_done0 = 1'b1;
                end
                if (hit_bp1) begin
                    bp_done1 = 1'b1;
                end
            end else begin
                enc_iready = 1'b1;
            end

            @(posedge clk);
            #1;
            iter_count = iter_count + 1;
            if (enc_ivalid && enc_iready) begin
                handshake_count = handshake_count + 1;
                if (enc_ilast) begin
                    done = 1;
                end
            end

            if (iter_count > 200000) begin
                record_fail("drive_backpressure_pattern watchdog timeout");
                done = 1;
            end
        end

        @(negedge clk);
        enc_iready = 1'b1;
        phy_tx_start = 1'b0;
    end
endtask

task automatic capture_enc_stream;
    input integer stream_slot;
    input integer timeout_cycles;
    output integer handshake_cycles;
    output integer ilast_count;
    output integer ilast_position;
    output integer max_bram_addr;
    output integer state_mask;
    output integer psdu_addr_inc_count;
    output integer start_cycle;
    output integer end_cycle;

    integer idx;
    integer wait_idx;
    integer done;
    reg seen_start;
    reg [8:0] prev_addr_local;
    begin : capture_block
        idx = 0;
        ilast_count = 0;
        ilast_position = -1;
        max_bram_addr = 0;
        state_mask = 0;
        psdu_addr_inc_count = 0;
        start_cycle = -1;
        end_cycle = -1;
        done = 0;
        seen_start = 1'b0;
        prev_addr_local = 9'd0;

        if (!has_unknown_9(bram_addr)) begin
            prev_addr_local = bram_addr;
        end

        phase = PHASE_WAIT_START;

        begin : wait_loop
            for (wait_idx = 0; wait_idx < timeout_cycles; wait_idx = wait_idx + 1) begin
                @(posedge clk);
                #1;

                if (!has_unknown_9(bram_addr) && bram_addr > max_bram_addr) begin
                    max_bram_addr = bram_addr;
                end

                if (!has_unknown_9(bram_addr) && !has_unknown_9(prev_addr_local)) begin
                    if ((dut.FSM1_curr_state == FSM1_PSDU_DATA)
                            && (bram_addr == (prev_addr_local + 1'b1))) begin
                        psdu_addr_inc_count = psdu_addr_inc_count + 1;
                    end
                    prev_addr_local = bram_addr;
                end

                if (enc_ivalid && enc_iready) begin
                    if (!seen_start) begin
                        seen_start = 1'b1;
                        start_cycle = cycle_count;
                        phase = PHASE_CAPTURE;
                    end

                    case (dut.FSM1_curr_state)
                        FSM1_L_SIG: state_mask = state_mask | STATE_MASK_LSIG;
                        FSM1_SERVICE: state_mask = state_mask | STATE_MASK_SERVICE;
                        FSM1_PSDU_DATA: state_mask = state_mask | STATE_MASK_PSDU_DATA;
                        FSM1_PSDU_CRC: state_mask = state_mask | STATE_MASK_PSDU_CRC;
                        FSM1_TAIL: state_mask = state_mask | STATE_MASK_TAIL;
                        FSM1_PAD: state_mask = state_mask | STATE_MASK_PAD;
                        default: begin
                        end
                    endcase

                    store_stream_bit(stream_slot, idx, enc_idata);
                    idx = idx + 1;

                    if (idx >= STREAM_STRIDE) begin
                        record_fail("capture_enc_stream overflowed stream buffer");
                        done = 1;
                    end

                    if (enc_ilast) begin
                        ilast_count = ilast_count + 1;
                        ilast_position = idx - 1;
                        end_cycle = cycle_count;
                        done = 1;
                    end
                end

                if (done) begin
                    disable wait_loop;
                end
            end
        end

        handshake_cycles = idx;

        if (!seen_start) begin
            record_fail("capture_enc_stream did not observe frame start");
        end else if (end_cycle < 0) begin
            record_fail("capture_enc_stream timed out before enc_ilast");
        end

        phase = PHASE_NONE;
    end
endtask

task automatic wait_for_dut_idle;
    input integer timeout_cycles;
    integer idx;
    reg idle_seen;
    begin : wait_idle_block
        idle_seen = 1'b0;
        phase = PHASE_WAIT_START;

        begin : idle_loop
            for (idx = 0; idx < timeout_cycles; idx = idx + 1) begin
                @(posedge clk);
                #1;
                if (dut.FSM1_curr_state == FSM1_IDLE) begin
                    idle_seen = 1'b1;
                    disable idle_loop;
                end
            end
        end

        if (!idle_seen) begin
            record_fail("DUT did not return to IDLE within timeout");
        end

        phase = PHASE_NONE;
    end
endtask

////////////////////////////////////////////////////////////////////////////////////
// Check layer.
////////////////////////////////////////////////////////////////////////////////////
task automatic check_frame_length;
    input [3:0] check_mcs;
    input integer check_length_bytes;
    input integer actual_handshake_cycles;
    input integer actual_ilast_count;
    integer expected_cycles;
    integer expected_pad;
    begin
        expected_cycles = calc_expected_handshake_cycles(check_length_bytes, check_mcs);
        expected_pad = calc_pad_bits(check_length_bytes, check_mcs);

        if (actual_handshake_cycles != expected_cycles) begin
            $display("INFO: testcase=%0d expected_handshake=%0d actual_handshake=%0d mcs=0x%0h len=%0d",
                current_case_id, expected_cycles, actual_handshake_cycles, check_mcs, check_length_bytes);
            record_fail("enc_handshake_cycles mismatch");
        end

        if (actual_ilast_count != 1) begin
            $display("INFO: testcase=%0d actual_ilast_count=%0d", current_case_id, actual_ilast_count);
            record_fail("enc_ilast must appear exactly once");
        end

        $display("INFO: testcase=%0d mcs=0x%0h len=%0d expected_pad=%0d handshake=%0d",
            current_case_id, check_mcs, check_length_bytes, expected_pad, actual_handshake_cycles);
    end
endtask

task automatic check_last_position;
    input integer actual_handshake_cycles;
    input integer actual_ilast_position;
    begin
        if (actual_handshake_cycles <= 0) begin
            record_fail("actual_handshake_cycles must be positive");
        end else if (actual_ilast_position != (actual_handshake_cycles - 1)) begin
            $display("INFO: testcase=%0d handshake=%0d ilast_position=%0d",
                current_case_id, actual_handshake_cycles, actual_ilast_position);
            record_fail("enc_ilast position is not at final handshake");
        end
    end
endtask

task automatic check_required_states_seen;
    input integer actual_state_mask;
    begin
        if ((actual_state_mask & STATE_MASK_REQUIRED) != STATE_MASK_REQUIRED) begin
            $display("INFO: testcase=%0d state_mask=0x%0h required=0x%0h",
                current_case_id, actual_state_mask, STATE_MASK_REQUIRED);
            record_fail("frame did not traverse all required FSM1 states");
        end
    end
endtask

task automatic check_bram_addr_max;
    input integer check_length_bytes;
    input integer actual_max_bram_addr;
    integer expected_max_bram_addr;
    begin
        expected_max_bram_addr = calc_expected_bram_addr_max(check_length_bytes);
        if (actual_max_bram_addr != expected_max_bram_addr) begin
            $display("INFO: testcase=%0d expected_max_bram_addr=%0d actual_max_bram_addr=%0d len=%0d",
                current_case_id, expected_max_bram_addr, actual_max_bram_addr, check_length_bytes);
            record_fail("bram_addr max value mismatch");
        end
    end
endtask

task automatic check_psdu_addr_increment_count;
    input integer check_length_bytes;
    input integer actual_psdu_addr_inc_count;
    integer expected_inc_count;
    begin
        expected_inc_count = calc_expected_psdu_addr_inc(check_length_bytes);
        if (actual_psdu_addr_inc_count != expected_inc_count) begin
            $display("INFO: testcase=%0d expected_psdu_addr_inc=%0d actual_psdu_addr_inc=%0d len=%0d",
                current_case_id, expected_inc_count, actual_psdu_addr_inc_count, check_length_bytes);
            record_fail("PSDU_DATA bram_addr increment count mismatch");
        end
    end
endtask

task automatic compare_streams_exact;
    input integer stream_slot_a;
    input integer stream_slot_b;
    input integer sample_count;
    input [8*120-1:0] compare_name;
    integer idx;
    reg mismatch_found;
    begin
        mismatch_found = 1'b0;

        if (sample_count < 0 || sample_count > STREAM_STRIDE) begin
            record_fail("compare_streams_exact got invalid sample_count");
        end else begin
            for (idx = 0; idx < sample_count; idx = idx + 1) begin
                if (get_stream_bit(stream_slot_a, idx) !== get_stream_bit(stream_slot_b, idx)) begin
                    mismatch_found = 1'b1;
                end
            end

            if (mismatch_found) begin
                record_fail(compare_name);
            end
        end
    end
endtask

task automatic check_streams_not_identical;
    input integer stream_slot_a;
    input integer stream_slot_b;
    input integer sample_count;
    integer idx;
    reg any_diff;
    begin
        any_diff = 1'b0;

        if (sample_count < 0 || sample_count > STREAM_STRIDE) begin
            record_fail("check_streams_not_identical got invalid sample_count");
        end else begin
            for (idx = 0; idx < sample_count; idx = idx + 1) begin
                if (get_stream_bit(stream_slot_a, idx) !== get_stream_bit(stream_slot_b, idx)) begin
                    any_diff = 1'b1;
                end
            end

            if (!any_diff) begin
                record_fail("two frames unexpectedly produced identical stream");
            end
        end
    end
endtask

task automatic log_case_metrics;
    input [3:0]  log_mcs;
    input [11:0] log_length;
    input [6:0]  log_seed;
    input integer log_handshake_cycles;
    input integer log_ilast_count;
    input integer log_max_bram_addr;
    begin
        $display("INFO: testcase=%0d mcs=0x%0h length=%0d scram_seed=0x%0h handshake=%0d ilast_count=%0d bram_addr_max=%0d",
            current_case_id, log_mcs, log_length, log_seed,
            log_handshake_cycles, log_ilast_count, log_max_bram_addr);
    end
endtask

////////////////////////////////////////////////////////////////////////////////////
// Testcases.
////////////////////////////////////////////////////////////////////////////////////
task automatic run_tc_001_reset_idle;
    begin
        start_case(TC_FSM1_001);
        apply_reset_cycles(12);
        hold_idle_cycles(24);
        finish_case();
    end
endtask

task automatic run_tc_002_single_frame;
    integer h0;
    integer il0;
    integer lp0;
    integer max_addr0;
    integer state_mask0;
    integer psdu_inc0;
    integer start_cycle0;
    integer end_cycle0;
    begin
        start_case(TC_FSM1_002);
        apply_reset_cycles(12);
        hold_idle_cycles(8);
        load_vector_pad_stim0();

        fork
            drive_backpressure_pattern(-1, -1, 0);
            capture_enc_stream(STREAM_SLOT_0, 4096,
                h0, il0, lp0, max_addr0, state_mask0, psdu_inc0, start_cycle0, end_cycle0);
        join

        check_frame_length(stim_mcs, stim_length_bytes, h0, il0);
        check_last_position(h0, lp0);
        check_required_states_seen(state_mask0);
        check_bram_addr_max(stim_length_bytes, max_addr0);
        check_psdu_addr_increment_count(stim_length_bytes, psdu_inc0);

        log_case_metrics(stim_mcs, stim_length_bytes, stim_scram_seed, h0, il0, max_addr0);
        finish_case();
    end
endtask

task automatic run_tc_003_backpressure;
    integer h0;
    integer il0;
    integer lp0;
    integer max_addr0;
    integer state_mask0;
    integer psdu_inc0;
    integer start_cycle0;
    integer end_cycle0;

    integer h1;
    integer il1;
    integer lp1;
    integer max_addr1;
    integer state_mask1;
    integer psdu_inc1;
    integer start_cycle1;
    integer end_cycle1;
    begin
        start_case(TC_FSM1_003);

        apply_reset_cycles(12);
        load_vector_pad_stim0();
        fork
            drive_backpressure_pattern(-1, -1, 0);
            capture_enc_stream(STREAM_SLOT_0, 4096,
                h0, il0, lp0, max_addr0, state_mask0, psdu_inc0, start_cycle0, end_cycle0);
        join

        check_frame_length(stim_mcs, stim_length_bytes, h0, il0);
        check_last_position(h0, lp0);

        apply_reset_cycles(12);
        load_vector_pad_stim0();
        enable_pause_freeze_check = 1'b1;

        fork
            drive_backpressure_pattern(8, 70, 6);
            capture_enc_stream(STREAM_SLOT_1, 4096,
                h1, il1, lp1, max_addr1, state_mask1, psdu_inc1, start_cycle1, end_cycle1);
        join

        enable_pause_freeze_check = 1'b0;

        check_frame_length(stim_mcs, stim_length_bytes, h1, il1);
        check_last_position(h1, lp1);
        check_required_states_seen(state_mask1);
        check_bram_addr_max(stim_length_bytes, max_addr1);
        check_psdu_addr_increment_count(stim_length_bytes, psdu_inc1);

        if (h0 != h1) begin
            $display("INFO: testcase=%0d baseline_handshake=%0d bp_handshake=%0d", current_case_id, h0, h1);
            record_fail("backpressure changed total handshake length");
        end

        compare_streams_exact(STREAM_SLOT_0, STREAM_SLOT_1, h0,
            "backpressure stream must match no-backpressure baseline");

        log_case_metrics(stim_mcs, stim_length_bytes, stim_scram_seed, h1, il1, max_addr1);
        finish_case();
    end
endtask

task automatic run_tc_004_cross_boundary;
    integer h0;
    integer il0;
    integer lp0;
    integer max_addr0;
    integer state_mask0;
    integer psdu_inc0;
    integer start_cycle0;
    integer end_cycle0;
    begin
        start_case(TC_FSM1_004);
        apply_reset_cycles(12);
        load_vector_cross_boundary_stim0();

        fork
            drive_backpressure_pattern(-1, -1, 0);
            capture_enc_stream(STREAM_SLOT_0, 8192,
                h0, il0, lp0, max_addr0, state_mask0, psdu_inc0, start_cycle0, end_cycle0);
        join

        check_frame_length(stim_mcs, stim_length_bytes, h0, il0);
        check_last_position(h0, lp0);
        check_required_states_seen(state_mask0);
        check_bram_addr_max(stim_length_bytes, max_addr0);
        check_psdu_addr_increment_count(stim_length_bytes, psdu_inc0);

        if (psdu_inc0 < 2) begin
            record_fail("cross-boundary case expected at least two PSDU addr increments");
        end

        log_case_metrics(stim_mcs, stim_length_bytes, stim_scram_seed, h0, il0, max_addr0);
        finish_case();
    end
endtask

task automatic run_tc_005_non_multiple_pad;
    integer h0;
    integer il0;
    integer lp0;
    integer max_addr0;
    integer state_mask0;
    integer psdu_inc0;
    integer start_cycle0;
    integer end_cycle0;
    integer pad_bits_expected;
    begin
        start_case(TC_FSM1_005);
        apply_reset_cycles(12);
        load_vector_pad_stim0();

        pad_bits_expected = calc_pad_bits(stim_length_bytes, stim_mcs);
        if (pad_bits_expected == 0) begin
            record_fail("TC005 requires non-zero PAD bits");
        end

        fork
            drive_backpressure_pattern(-1, -1, 0);
            capture_enc_stream(STREAM_SLOT_0, 4096,
                h0, il0, lp0, max_addr0, state_mask0, psdu_inc0, start_cycle0, end_cycle0);
        join

        check_frame_length(stim_mcs, stim_length_bytes, h0, il0);
        check_last_position(h0, lp0);
        check_required_states_seen(state_mask0);
        check_bram_addr_max(stim_length_bytes, max_addr0);
        check_psdu_addr_increment_count(stim_length_bytes, psdu_inc0);

        log_case_metrics(stim_mcs, stim_length_bytes, stim_scram_seed, h0, il0, max_addr0);
        finish_case();
    end
endtask

task automatic run_tc_006_near_pad_boundary;
    integer h0;
    integer il0;
    integer lp0;
    integer max_addr0;
    integer state_mask0;
    integer psdu_inc0;
    integer start_cycle0;
    integer end_cycle0;
    integer pad_bits_expected;
    begin
        start_case(TC_FSM1_006);
        apply_reset_cycles(12);
        load_vector_min_pad_stim1();

        pad_bits_expected = calc_pad_bits(stim_length_bytes, stim_mcs);
        if (pad_bits_expected != 2) begin
            $display("INFO: testcase=%0d expected_min_pad=2 actual_pad=%0d", current_case_id, pad_bits_expected);
            record_fail("TC006 expects minimum PAD=2 under current FSM1 implementation");
        end

        fork
            drive_backpressure_pattern(-1, -1, 0);
            capture_enc_stream(STREAM_SLOT_0, 4096,
                h0, il0, lp0, max_addr0, state_mask0, psdu_inc0, start_cycle0, end_cycle0);
        join

        check_frame_length(stim_mcs, stim_length_bytes, h0, il0);
        check_last_position(h0, lp0);
        check_required_states_seen(state_mask0);
        check_bram_addr_max(stim_length_bytes, max_addr0);
        check_psdu_addr_increment_count(stim_length_bytes, psdu_inc0);

        log_case_metrics(stim_mcs, stim_length_bytes, stim_scram_seed, h0, il0, max_addr0);
        finish_case();
    end
endtask

task automatic run_tc_007_two_frames;
    integer h0;
    integer il0;
    integer lp0;
    integer max_addr0;
    integer state_mask0;
    integer psdu_inc0;
    integer start_cycle0;
    integer end_cycle0;

    integer h1;
    integer il1;
    integer lp1;
    integer max_addr1;
    integer state_mask1;
    integer psdu_inc1;
    integer start_cycle1;
    integer end_cycle1;
    begin
        start_case(TC_FSM1_007);
        apply_reset_cycles(12);

        load_vector_pad_stim0();
        fork
            drive_backpressure_pattern(-1, -1, 0);
            capture_enc_stream(STREAM_SLOT_0, 4096,
                h0, il0, lp0, max_addr0, state_mask0, psdu_inc0, start_cycle0, end_cycle0);
        join

        check_frame_length(stim_mcs, stim_length_bytes, h0, il0);
        check_last_position(h0, lp0);
        check_required_states_seen(state_mask0);
        check_bram_addr_max(stim_length_bytes, max_addr0);
        check_psdu_addr_increment_count(stim_length_bytes, psdu_inc0);
        wait_for_dut_idle(128);
        apply_reset_cycles(12);

        load_vector_alt_stim1();
        hold_idle_cycles(2);

        fork
            drive_backpressure_pattern(-1, -1, 0);
            capture_enc_stream(STREAM_SLOT_1, 4096,
                h1, il1, lp1, max_addr1, state_mask1, psdu_inc1, start_cycle1, end_cycle1);
        join

        check_frame_length(stim_mcs, stim_length_bytes, h1, il1);
        check_last_position(h1, lp1);
        check_required_states_seen(state_mask1);
        check_bram_addr_max(stim_length_bytes, max_addr1);
        check_psdu_addr_increment_count(stim_length_bytes, psdu_inc1);

        check_streams_not_identical(STREAM_SLOT_0, STREAM_SLOT_1,
            (h0 < h1) ? h0 : h1);

        log_case_metrics(4'b1011, 12'd19, 7'h5d, h0, il0, max_addr0);
        log_case_metrics(stim_mcs, stim_length_bytes, stim_scram_seed, h1, il1, max_addr1);
        finish_case();
    end
endtask

task automatic run_tc_008_openwifi_compare;
    begin
        start_case(TC_FSM1_008);
        $display("INFO: TC-FSM1-008 requires external openwifi reference model; skipped in this tb");
        finish_case();
    end
endtask

task automatic run_selected_cases;
    begin
        case (TESTCASE)
            0: begin
                run_tc_001_reset_idle();
                run_tc_002_single_frame();
                run_tc_003_backpressure();
                run_tc_004_cross_boundary();
                run_tc_005_non_multiple_pad();
                run_tc_006_near_pad_boundary();
                run_tc_007_two_frames();
                $display("INFO: TESTCASE=0 runs TC001~TC007; TC008 is optional and skipped by default");
            end
            TC_FSM1_001: run_tc_001_reset_idle();
            TC_FSM1_002: run_tc_002_single_frame();
            TC_FSM1_003: run_tc_003_backpressure();
            TC_FSM1_004: run_tc_004_cross_boundary();
            TC_FSM1_005: run_tc_005_non_multiple_pad();
            TC_FSM1_006: run_tc_006_near_pad_boundary();
            TC_FSM1_007: run_tc_007_two_frames();
            TC_FSM1_008: run_tc_008_openwifi_compare();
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
// Global monitor for phase-dependent invariants.
////////////////////////////////////////////////////////////////////////////////////
always #5 clk = ~clk;
always @(posedge clk) begin
    cycle_count = cycle_count + 1;
    #1;

    if (phase == PHASE_RESET || phase == PHASE_IDLE || phase == PHASE_WAIT_START || phase == PHASE_CAPTURE) begin
        if (has_unknown_1(enc_ivalid)) begin
            record_fail("enc_ivalid contains X/Z");
        end
        if (has_unknown_1(enc_ilast)) begin
            record_fail("enc_ilast contains X/Z");
        end
        if (has_unknown_9(bram_addr)) begin
            record_fail("bram_addr contains X/Z");
        end
    end

    if (enc_ivalid && has_unknown_2(enc_idata)) begin
        record_fail("enc_idata contains X/Z while enc_ivalid is high");
    end

    if (enc_ilast && !enc_ivalid) begin
        record_fail("enc_ilast asserted while enc_ivalid is low");
    end

    if (phase == PHASE_RESET && arest) begin
        if (bram_addr !== 9'd0) begin
            record_fail("bram_addr must stay 0 during reset");
        end
        if (enc_ivalid !== 1'b0) begin
            record_fail("enc_ivalid must stay 0 during reset");
        end
        if (enc_ilast !== 1'b0) begin
            record_fail("enc_ilast must stay 0 during reset");
        end
    end

    if (phase == PHASE_IDLE) begin
        if (enc_ivalid !== 1'b0) begin
            record_fail("enc_ivalid must stay 0 during idle");
        end
        if (enc_ilast !== 1'b0) begin
            record_fail("enc_ilast must stay 0 during idle");
        end
    end

    if (enable_pause_freeze_check && !arest && enc_ivalid && !enc_iready && prev_valid) begin
        if (dut.FSM1_curr_state !== prev_state) begin
            record_fail("FSM1 state changed while enc_iready=0");
        end
        if (dut.plcp_bit_cnt !== prev_plcp_bit_cnt) begin
            record_fail("plcp_bit_cnt changed while enc_iready=0");
        end
        if (dut.service_bit_cnt !== prev_service_bit_cnt) begin
            record_fail("service_bit_cnt changed while enc_iready=0");
        end
        if (dut.crc_bit_cnt !== prev_crc_bit_cnt) begin
            record_fail("crc_bit_cnt changed while enc_iready=0");
        end
        if (dut.psdu_bit_cnt !== prev_psdu_bit_cnt) begin
            record_fail("psdu_bit_cnt changed while enc_iready=0");
        end
        if (dut.dbps_bit_cnt !== prev_dbps_bit_cnt) begin
            record_fail("dbps_bit_cnt changed while enc_iready=0");
        end
        if (bram_addr !== prev_bram_addr) begin
            record_fail("bram_addr changed while enc_iready=0");
        end
    end

    if (arest) begin
        prev_valid = 1'b0;
    end else begin
        prev_valid = 1'b1;
        prev_state = dut.FSM1_curr_state;
        prev_plcp_bit_cnt = dut.plcp_bit_cnt;
        prev_service_bit_cnt = dut.service_bit_cnt;
        prev_crc_bit_cnt = dut.crc_bit_cnt;
        prev_psdu_bit_cnt = dut.psdu_bit_cnt;
        prev_dbps_bit_cnt = dut.dbps_bit_cnt;
        prev_bram_addr = bram_addr;
    end
end

initial begin
    tb_init();

    $dumpfile("tx_fsm1_bb_gen_tb.vcd");
    $dumpvars(0, tx_fsm1_bb_gen_tb);

    run_selected_cases();
    print_summary();

    $finish;
end

endmodule
