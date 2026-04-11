`timescale 1ns / 1ps

module ifft_sdf_64_tb;

parameter integer TESTCASE = 0;

reg         i_clk;
reg         i_reset;
reg         i_ce;
reg  [31:0] i_data;
wire        o_sync;
wire [31:0] o_data;

integer cycle_count;
integer total_case_count;
integer passed_case_count;
integer failed_case_count;
integer current_case_fail_count;
integer current_case_id;

reg [8*64-1:0] current_case_name;

localparam PHASE_NONE         = 0;
localparam PHASE_RESET        = 1;
localparam PHASE_IDLE         = 2;
localparam PHASE_WAIT_SYNC    = 3;
localparam PHASE_CAPTURE      = 4;
localparam PHASE_DONE         = 5;

integer phase;

reg [31:0] stim_frame     [0:63];
reg [31:0] stim_frame_alt [0:63];
reg [31:0] frame_0        [0:63];
reg [31:0] frame_1        [0:63];
reg [31:0] frame_2        [0:63];
reg [31:0] frame_3        [0:63];

ifft_sdf_64 dut (
    .i_clk(i_clk),
    .i_reset(i_reset),
    .i_ce(i_ce),
    .i_data(i_data),
    .o_sync(o_sync),
    .o_data(o_data)
);

function has_unknown_1;
    input value;
    begin
        has_unknown_1 = (value !== 1'b0) && (value !== 1'b1);
    end
endfunction

function has_unknown_32;
    input [31:0] value;
    begin
        has_unknown_32 = (^value === 1'bx);
    end
endfunction

function [15:0] abs16;
    input [15:0] value;
    begin
        if (value[15] == 1'b1) begin
            abs16 = (~value) + 16'd1;
        end else begin
            abs16 = value;
        end
    end
endfunction

function [31:0] get_frame_sample;
    input integer frame_sel;
    input integer idx;
    begin
        case (frame_sel)
            0: get_frame_sample = frame_0[idx];
            1: get_frame_sample = frame_1[idx];
            2: get_frame_sample = frame_2[idx];
            3: get_frame_sample = frame_3[idx];
            default: get_frame_sample = 32'hxxxx_xxxx;
        endcase
    end
endfunction

task automatic record_fail;
    input [8*120-1:0] msg;
    begin
        current_case_fail_count = current_case_fail_count + 1;
        $display("FAIL: testcase=%0d cycle=%0d %0s", current_case_id, cycle_count, msg);
    end
endtask

task automatic clear_stim_frames;
    integer idx;
    begin
        for (idx = 0; idx < 64; idx = idx + 1) begin
            stim_frame[idx] = 32'h0000_0000;
            stim_frame_alt[idx] = 32'h0000_0000;
        end
    end
endtask

task automatic clear_capture_frames;
    integer idx;
    begin
        for (idx = 0; idx < 64; idx = idx + 1) begin
            frame_0[idx] = 32'h0000_0000;
            frame_1[idx] = 32'h0000_0000;
            frame_2[idx] = 32'h0000_0000;
            frame_3[idx] = 32'h0000_0000;
        end
    end
endtask

task automatic store_frame_sample;
    input integer frame_sel;
    input integer idx;
    input [31:0] value;
    begin
        case (frame_sel)
            0: frame_0[idx] = value;
            1: frame_1[idx] = value;
            2: frame_2[idx] = value;
            3: frame_3[idx] = value;
            default: record_fail("store_frame_sample got invalid frame selector");
        endcase
    end
endtask

task automatic tb_init;
    begin
        i_clk = 1'b0;
        i_reset = 1'b1;
        i_ce = 1'b0;
        i_data = 32'h0000_0000;
        cycle_count = 0;
        total_case_count = 0;
        passed_case_count = 0;
        failed_case_count = 0;
        current_case_fail_count = 0;
        current_case_id = 0;
        current_case_name = "";
        phase = PHASE_NONE;
        clear_stim_frames();
        clear_capture_frames();
    end
endtask

task automatic start_case;
    input integer case_id;
    input [8*64-1:0] case_name;
    begin
        total_case_count = total_case_count + 1;
        current_case_id = case_id;
        current_case_name = case_name;
        current_case_fail_count = 0;
        phase = PHASE_NONE;
        i_reset = 1'b1;
        i_ce = 1'b0;
        i_data = 32'h0000_0000;
        clear_stim_frames();
        clear_capture_frames();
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

task automatic apply_reset_cycles;
    input integer reset_cycles;
    integer idx;
    begin
        phase = PHASE_RESET;
        i_reset = 1'b1;
        i_ce = 1'b0;
        i_data = 32'h0000_0000;
        for (idx = 0; idx < reset_cycles; idx = idx + 1) begin
            @(posedge i_clk);
        end
    end
endtask

task automatic hold_idle_cycles;
    input integer idle_cycles;
    integer idx;
    begin
        phase = PHASE_IDLE;
        i_reset = 1'b0;
        i_ce = 1'b0;
        i_data = 32'h0000_0000;
        for (idx = 0; idx < idle_cycles; idx = idx + 1) begin
            @(posedge i_clk);
        end
    end
endtask

task automatic load_zero_vector;
    integer idx;
    begin
        for (idx = 0; idx < 64; idx = idx + 1) begin
            stim_frame[idx] = 32'h0000_0000;
        end
    end
endtask

task automatic load_dc_tone_vector;
    integer idx;
    begin
        for (idx = 0; idx < 64; idx = idx + 1) begin
            stim_frame[idx] = 32'h0000_0000;
        end
        stim_frame[0] = {16'h1000, 16'h0000};
    end
endtask

task automatic load_conj_sym_vector;
    integer idx;
    begin
        for (idx = 0; idx < 64; idx = idx + 1) begin
            stim_frame[idx] = 32'h0000_0000;
        end
        stim_frame[3]  = {16'h0800, 16'h0400};
        stim_frame[61] = {16'h0800, 16'hFC00};
        stim_frame[7]  = {16'h0400, 16'h0000};
        stim_frame[57] = {16'h0400, 16'h0000};
    end
endtask

task automatic load_mix_fixed_vector_a;
    integer idx;
    begin
        for (idx = 0; idx < 64; idx = idx + 1) begin
            stim_frame[idx] = 32'h0000_0000;
        end
        stim_frame[0]  = {16'h0200, 16'h0000};
        stim_frame[2]  = {16'h0600, 16'h0100};
        stim_frame[5]  = {16'hFC00, 16'h0200};
        stim_frame[11] = {16'h0300, 16'hFD00};
        stim_frame[17] = {16'h0080, 16'h0040};
        stim_frame[23] = {16'hFE00, 16'h0100};
        stim_frame[31] = {16'h0400, 16'h0000};
        stim_frame[40] = {16'h0100, 16'hFF00};
        stim_frame[48] = {16'hFD80, 16'h0080};
        stim_frame[54] = {16'h0280, 16'h0180};
        stim_frame[63] = {16'h0100, 16'h0000};
    end
endtask

task automatic load_mix_fixed_vector_b;
    integer idx;
    begin
        for (idx = 0; idx < 64; idx = idx + 1) begin
            stim_frame[idx] = 32'h0000_0000;
        end
        stim_frame[1]  = {16'h0300, 16'h0000};
        stim_frame[4]  = {16'h0100, 16'h0100};
        stim_frame[9]  = {16'hFE80, 16'h0200};
        stim_frame[13] = {16'h0500, 16'hFF00};
        stim_frame[21] = {16'h0040, 16'h0020};
        stim_frame[28] = {16'hFC80, 16'h0080};
        stim_frame[34] = {16'h0200, 16'hFE00};
        stim_frame[44] = {16'h0180, 16'h0100};
        stim_frame[52] = {16'hFD00, 16'hFF80};
        stim_frame[60] = {16'h0080, 16'h0000};
    end
endtask

task automatic load_mix_fixed_vector_b_to_alt;
    integer idx;
    begin
        for (idx = 0; idx < 64; idx = idx + 1) begin
            stim_frame_alt[idx] = 32'h0000_0000;
        end
        stim_frame_alt[1]  = {16'h0300, 16'h0000};
        stim_frame_alt[4]  = {16'h0100, 16'h0100};
        stim_frame_alt[9]  = {16'hFE80, 16'h0200};
        stim_frame_alt[13] = {16'h0500, 16'hFF00};
        stim_frame_alt[21] = {16'h0040, 16'h0020};
        stim_frame_alt[28] = {16'hFC80, 16'h0080};
        stim_frame_alt[34] = {16'h0200, 16'hFE00};
        stim_frame_alt[44] = {16'h0180, 16'h0100};
        stim_frame_alt[52] = {16'hFD00, 16'hFF80};
        stim_frame_alt[60] = {16'h0080, 16'h0000};
    end
endtask

task automatic drive_stim_frame;
    input integer pause_after_sample;
    input integer pause_cycles;
    input integer tail_cycles;
    integer idx;
    integer pause_idx;
    begin
        @(negedge i_clk);
        i_reset = 1'b0;
        i_ce = 1'b1;
        i_data = 32'h0000_0000;

        for (idx = 0; idx < 64; idx = idx + 1) begin
            @(negedge i_clk);
            i_reset = 1'b0;
            i_ce = 1'b1;
            i_data = stim_frame[idx];

            if (pause_after_sample >= 0 && idx == pause_after_sample) begin
                for (pause_idx = 0; pause_idx < pause_cycles; pause_idx = pause_idx + 1) begin
                    @(negedge i_clk);
                    i_reset = 1'b0;
                    i_ce = 1'b0;
                    i_data = 32'h0000_0000;
                end
            end
        end

        for (idx = 0; idx < tail_cycles; idx = idx + 1) begin
            @(negedge i_clk);
            i_reset = 1'b0;
            i_ce = 1'b1;
            i_data = 32'h0000_0000;
        end

        @(negedge i_clk);
        i_ce = 1'b0;
        i_data = 32'h0000_0000;
    end
endtask

task automatic drive_two_frames_back_to_back;
    input integer tail_cycles;
    integer idx;
    begin
        @(negedge i_clk);
        i_reset = 1'b0;
        i_ce = 1'b1;
        i_data = 32'h0000_0000;

        for (idx = 0; idx < 64; idx = idx + 1) begin
            @(negedge i_clk);
            i_reset = 1'b0;
            i_ce = 1'b1;
            i_data = stim_frame[idx];
        end

        for (idx = 0; idx < 64; idx = idx + 1) begin
            @(negedge i_clk);
            i_reset = 1'b0;
            i_ce = 1'b1;
            i_data = stim_frame_alt[idx];
        end

        for (idx = 0; idx < tail_cycles; idx = idx + 1) begin
            @(negedge i_clk);
            i_reset = 1'b0;
            i_ce = 1'b1;
            i_data = 32'h0000_0000;
        end

        @(negedge i_clk);
        i_ce = 1'b0;
        i_data = 32'h0000_0000;
    end
endtask

task automatic capture_dut_frame;
    input integer frame_sel;
    input integer timeout_cycles;
    integer wait_idx;
    integer sample_idx;
    reg sync_seen;
    begin : capture_block
        sync_seen = 1'b0;
        phase = PHASE_WAIT_SYNC;

        begin : wait_sync_loop
            for (wait_idx = 0; wait_idx < timeout_cycles; wait_idx = wait_idx + 1) begin
                @(posedge i_clk);
                #1;

                if (o_sync === 1'b1) begin
                    sync_seen = 1'b1;
                    phase = PHASE_CAPTURE;
                    store_frame_sample(frame_sel, 0, o_data);

                    for (sample_idx = 1; sample_idx < 64; sample_idx = sample_idx + 1) begin
                        @(posedge i_clk);
                        #1;

                        if (o_sync !== 1'b0) begin
                            record_fail("o_sync must stay low within captured frame");
                        end

                        store_frame_sample(frame_sel, sample_idx, o_data);
                    end

                    phase = PHASE_NONE;
                    disable wait_sync_loop;
                end
            end
        end

        if (!sync_seen) begin
            record_fail("did not observe o_sync within timeout");
        end

        phase = PHASE_NONE;
    end
endtask

task automatic check_frame_all_zero;
    input integer frame_sel;
    integer idx;
    begin
        for (idx = 0; idx < 64; idx = idx + 1) begin
            if (get_frame_sample(frame_sel, idx) !== 32'h0000_0000) begin
                record_fail("frame expected to be all zero");
            end
        end
    end
endtask

task automatic check_frame_not_all_zero;
    input integer frame_sel;
    integer idx;
    reg found_non_zero;
    begin
        found_non_zero = 1'b0;
        for (idx = 0; idx < 64; idx = idx + 1) begin
            if (get_frame_sample(frame_sel, idx) !== 32'h0000_0000) begin
                found_non_zero = 1'b1;
            end
        end

        if (!found_non_zero) begin
            record_fail("frame unexpectedly became all zero");
        end
    end
endtask

task automatic check_frame_constant;
    input integer frame_sel;
    integer idx;
    reg [31:0] ref_sample;
    begin
        ref_sample = get_frame_sample(frame_sel, 0);
        for (idx = 1; idx < 64; idx = idx + 1) begin
            if (get_frame_sample(frame_sel, idx) !== ref_sample) begin
                record_fail("frame expected to be constant across all 64 samples");
            end
        end
    end
endtask

task automatic check_frame_imag_small;
    input integer frame_sel;
    input [15:0] tolerance;
    integer idx;
    reg [31:0] sample_val;
    begin
        for (idx = 0; idx < 64; idx = idx + 1) begin
            sample_val = get_frame_sample(frame_sel, idx);
            if (abs16(sample_val[15:0]) > tolerance) begin
                record_fail("frame imaginary component exceeded tolerance");
            end
        end
    end
endtask

task automatic compare_frames_exact;
    input integer frame_sel_a;
    input integer frame_sel_b;
    input [8*80-1:0] compare_name;
    integer idx;
    begin
        for (idx = 0; idx < 64; idx = idx + 1) begin
            if (get_frame_sample(frame_sel_a, idx) !== get_frame_sample(frame_sel_b, idx)) begin
                record_fail(compare_name);
            end
        end
    end
endtask

task automatic run_tc_001_reset_idle;
    begin
        start_case(1, "TC-IFFT-001 reset and idle behavior");
        apply_reset_cycles(12);
        hold_idle_cycles(24);
        finish_case();
    end
endtask

task automatic run_tc_002_all_zero_input;
    begin
        start_case(2, "TC-IFFT-002 all zero input");
        apply_reset_cycles(12);
        load_zero_vector();

        fork
            drive_stim_frame(-1, 0, 256);
            capture_dut_frame(0, 512);
        join

        check_frame_all_zero(0);
        finish_case();
    end
endtask

task automatic run_tc_003_single_tone_input;
    begin
        start_case(3, "TC-IFFT-003 single tone input");
        apply_reset_cycles(12);
        load_dc_tone_vector();

        fork
            drive_stim_frame(-1, 0, 256);
            capture_dut_frame(0, 512);
        join

        check_frame_not_all_zero(0);
        check_frame_constant(0);
        check_frame_imag_small(0, 16'd1);
        finish_case();
    end
endtask

task automatic run_tc_004_conj_sym_input;
    begin
        start_case(4, "TC-IFFT-004 conjugate symmetric input");
        apply_reset_cycles(12);
        load_conj_sym_vector();

        fork
            drive_stim_frame(-1, 0, 256);
            capture_dut_frame(0, 512);
        join

        check_frame_not_all_zero(0);
        check_frame_imag_small(0, 16'd2);
        finish_case();
    end
endtask

task automatic run_tc_005_fixed_mix_repeatability;
    begin
        start_case(5, "TC-IFFT-005 fixed mixed vector repeatability");

        apply_reset_cycles(12);
        load_mix_fixed_vector_a();
        fork
            drive_stim_frame(-1, 0, 256);
            capture_dut_frame(0, 512);
        join

        apply_reset_cycles(12);
        load_mix_fixed_vector_a();
        fork
            drive_stim_frame(-1, 0, 256);
            capture_dut_frame(1, 512);
        join

        check_frame_not_all_zero(0);
        check_frame_not_all_zero(1);
        compare_frames_exact(0, 1, "fixed mixed vector should be deterministic across repeated runs");
        finish_case();
    end
endtask

task automatic run_tc_006_pause_resume;
    begin
        start_case(6, "TC-IFFT-006 i_ce pause and resume");

        apply_reset_cycles(12);
        load_mix_fixed_vector_a();
        fork
            drive_stim_frame(-1, 0, 256);
            capture_dut_frame(0, 512);
        join

        apply_reset_cycles(12);
        load_mix_fixed_vector_a();
        fork
            drive_stim_frame(20, 7, 256);
            capture_dut_frame(1, 512);
        join

        compare_frames_exact(0, 1, "pause/resume run should match continuous baseline frame");
        finish_case();
    end
endtask

task automatic run_tc_007;
    begin
        start_case(7, "TC-IFFT-007 continuous two frame streaming");

        apply_reset_cycles(12);
        load_mix_fixed_vector_a();
        fork
            drive_stim_frame(-1, 0, 256);
            capture_dut_frame(0, 512);
        join

        apply_reset_cycles(12);
        load_mix_fixed_vector_b();
        fork
            drive_stim_frame(-1, 0, 256);
            capture_dut_frame(1, 512);
        join

        apply_reset_cycles(12);
        load_mix_fixed_vector_a();
        load_mix_fixed_vector_b_to_alt();

        fork
            drive_two_frames_back_to_back(384);
            begin
                capture_dut_frame(2, 512);
                capture_dut_frame(3, 512);
            end
        join

        compare_frames_exact(0, 2, "first frame in back-to-back stream must match standalone baseline");
        compare_frames_exact(1, 3, "second frame in back-to-back stream must match standalone baseline");
        finish_case();
    end
endtask

task automatic run_tc_008_openwifi_compare;
    begin
        start_case(8, "TC-IFFT-008 openwifi compare");
        record_fail("TC-IFFT-008 is reserved; openwifi reference compare is not wired in this tb yet");
        finish_case();
    end
endtask

task automatic run_selected_cases;
    begin
        case (TESTCASE)
            0: begin
                run_tc_001_reset_idle();
                run_tc_002_all_zero_input();
                run_tc_003_single_tone_input();
                run_tc_004_conj_sym_input();
                run_tc_005_fixed_mix_repeatability();
                run_tc_006_pause_resume();
                run_tc_007();
            end
            1: run_tc_001_reset_idle();
            2: run_tc_002_all_zero_input();
            3: run_tc_003_single_tone_input();
            4: run_tc_004_conj_sym_input();
            5: run_tc_005_fixed_mix_repeatability();
            6: run_tc_006_pause_resume();
            7: run_tc_007();
            8: run_tc_008_openwifi_compare();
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

always #5 i_clk = ~i_clk;

always @(posedge i_clk) begin
    cycle_count = cycle_count + 1;
    #1;

    if (phase == PHASE_RESET || phase == PHASE_IDLE || phase == PHASE_WAIT_SYNC || phase == PHASE_CAPTURE) begin
        if (has_unknown_1(o_sync)) begin
            record_fail("o_sync contains X/Z");
        end
    end

    if (phase == PHASE_RESET || phase == PHASE_IDLE) begin
        if (has_unknown_32(o_data)) begin
            record_fail("o_data contains X/Z");
        end
    end

    if (phase == PHASE_CAPTURE) begin
        if (has_unknown_32(o_data)) begin
            record_fail("o_data contains X/Z during capture");
        end
    end

    if (phase == PHASE_RESET) begin
        if (o_sync !== 1'b0) begin
            record_fail("o_sync must stay 0 during reset");
        end

        if (o_data !== 32'h0000_0000) begin
            record_fail("o_data must stay 0 during reset");
        end
    end

    if (phase == PHASE_IDLE) begin
        if (o_sync !== 1'b0) begin
            record_fail("o_sync must stay 0 during idle");
        end
    end
end

initial begin
    tb_init();

    $dumpfile("ifft_sdf_64_tb.vcd");
    $dumpvars(0, ifft_sdf_64_tb);

    run_selected_cases();
    print_summary();

    $finish;
end

endmodule
