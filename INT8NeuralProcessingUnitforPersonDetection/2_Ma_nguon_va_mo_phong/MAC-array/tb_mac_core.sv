// tb_mac_core.sv -- testbench tu kiem tra cho mac_core.sv, doc tep vector golden
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Tham chieu doc lap: tep vector do pe_array_reference/export_rtl_vectors.py sinh
// tu golden_model.mac_schedule() (da tu kiem voi conv2d_int8_fast). Testbench
// dong vai "stub cua B": doc tep, nap trong so, ban beat, roi so ket qua.
//
// Dinh dang tep (moi dong mot lenh; du lieu hex bu hai, con lai thap phan):
//   C <case> <ten>                               bat dau mot ca thu
//   W <hang> <kslot> <w_0> .. <w_15>             ghi mot hang PE vao mot K-slot
//   D                                            drain: cho moi beat ra het
//   B <mode_b> <row_en> <col_en> <kidx> <k_first> <k_last>
//     <act...> <psum_0> .. <psum_15> <active_zero_gate> <active_no_gate>
//        act: che do A = 16 byte (act_row), che do B = 256 byte (act_pe, theo hang)
//        psum: hang psum mong doi SAU beat nay (int32)
//   END
//
// Moi beat duoc so tai xung o_psum_upd cua chinh no (dung hang doi, khong phu
// thuoc do tre): ca 16 psum, o_active_cnt, o_psum_valid (= k_last) va
// o_psum_mask (= col_en). Them vao do:
//   - chen stall ngau nhien STALL_PCT %
//   - cong activation KHONG dung (act_pe o che do A, act_row o che do B) bi nhoi
//     du lieu rac -> phat hien act_dist dung nham cong
//   - o hang/cot bi tat da co du lieu rac san trong tep vector
//
// ModelSim (chay trong thu muc MAC-array):
//   vlib work
//   vlog -sv ../common/npu_if_pkg.sv Booth_Encoder.v Partial_Products.v \
//            Partial_Products_Adder.v brentkung_adder.sv mac_unit.sv \
//            col_adder_tree.sv pe_array.sv act_dist.sv mac_core.sv tb_mac_core.sv
//   vsim -c tb_mac_core -do "run -all"                                      (465 beat tong hop)
//   vsim -c tb_mac_core +VEC=pe_array_reference/vectors/vww_layers.txt -do "run -all"  (11.536 beat VWW)
//   them -gBYPASS=1 de kiem bypass OI-3: duong tat cho dung gia tri phep nhan nen
//   moi psum phai Y HET (in_zp = -128 o moi ca la hop le vi bypass la phep dong nhat)
// KHONG dich chung voi pe_array_reference/*.sv (trung ten module).

module tb_mac_core;

    import npu_if_pkg::*;

    parameter bit PIPE_MUL  = 1'b1;
    parameter bit ZERO_GATE = 1'b1;
    parameter bit BYPASS    = 1'b0;
    parameter int STALL_PCT = 20;

    localparam int CW  = $clog2(ROWS*COLS + 1);   // 9
    localparam int LAT = 2 + PIPE_MUL;

    // ---------------- tin hieu ----------------
    logic                              clk = 1'b0, rst = 1'b1, stall = 1'b0;
    logic                              w_we = 1'b0;
    logic [RW-1:0]                     w_row = '0;
    logic [KW-1:0]                     w_addr = '0, kidx = '0;
    logic [COLS-1:0][DW-1:0]           w_data = '0;
    logic                              in_valid = 1'b0, mode_b = 1'b0;
    logic                              k_first = 1'b0, k_last = 1'b0;
    logic [ROWS-1:0]                   row_en = '0;
    logic [COLS-1:0]                   col_en = '0;
    logic [ROWS-1:0][DW-1:0]           act_row = '0;
    logic [ROWS-1:0][COLS-1:0][DW-1:0] act_pe = '0;

    logic [COLS-1:0][PSUM_W-1:0]       psum;
    logic                              psum_upd, psum_valid;
    logic [COLS-1:0]                   psum_mask;
    logic [CW-1:0]                     active_cnt, byp_cnt;

    mac_core #(.PIPE_MUL(PIPE_MUL), .ZERO_GATE(ZERO_GATE), .BYPASS(BYPASS)) dut (
        .i_clk(clk), .i_reset(rst), .i_stall(stall),
        .i_w_we(w_we), .i_w_row(w_row), .i_w_addr(w_addr), .i_w_data(w_data),
        .i_in_valid(in_valid), .i_mode_b(mode_b),
        .i_row_en(row_en), .i_col_en(col_en), .i_kidx(kidx),
        .i_k_first(k_first), .i_k_last(k_last),
        .i_act_row(act_row), .i_act_pe(act_pe), .i_in_zp(8'h80),
        .o_psum(psum), .o_psum_upd(psum_upd), .o_psum_valid(psum_valid),
        .o_psum_mask(psum_mask), .o_active_cnt(active_cnt), .o_byp_cnt(byp_cnt)
    );

    always #5 clk = ~clk;

    // ---------------- hang doi ket qua mong doi ----------------
    typedef struct packed {
        logic [COLS-1:0][PSUM_W-1:0] psum;
        logic [CW-1:0]               active;
        logic                        last;
        logic [COLS-1:0]             mask;
    } exp_t;

    exp_t q[$];
    int errors = 0, checks = 0, beats = 0, cases = 0;

    // so sanh o canh xuong, moi lan co xung o_psum_upd
    always @(negedge clk) begin
        if (!rst && psum_upd) begin
            exp_t e;
            if (q.size() == 0) begin
                errors++;
                if (errors <= 10) $display("FAIL t=%0t co o_psum_upd nhung khong con beat nao cho", $time);
            end else begin
                e = q.pop_front();
                checks++;
                for (int c = 0; c < COLS; c++)
                    if (psum[c] !== e.psum[c]) begin
                        errors++;
                        if (errors <= 10)
                            $display("FAIL t=%0t beat %0d psum[%0d]=%0d, mong doi %0d",
                                     $time, checks, c, $signed(psum[c]), $signed(e.psum[c]));
                    end
                if (active_cnt !== e.active || psum_valid !== e.last || psum_mask !== e.mask) begin
                    errors++;
                    if (errors <= 10)
                        $display("FAIL t=%0t beat %0d active=%0d/%0d valid=%0b/%0b mask=%h/%h (thuc/mong doi)",
                                 $time, checks, active_cnt, e.active, psum_valid, e.last, psum_mask, e.mask);
                end
            end
        end
    end

    // ---------------- cac task (doi tin hieu o canh xuong) ----------------
    task automatic write_w(input int row, input int slot, input logic [COLS-1:0][DW-1:0] data);
        @(negedge clk);
        in_valid = 1'b0; stall = 1'b0;
        w_we = 1'b1; w_row = row; w_addr = slot; w_data = data;
        @(negedge clk);
        w_we = 1'b0;
    endtask

    // dua mot beat cho toi khi duoc nhan (mot chu ky co stall = 0)
    task automatic send(input logic mb, input logic [ROWS-1:0] re, input logic [COLS-1:0] ce,
                        input int k, input logic kf, input logic kl,
                        input logic [ROWS-1:0][DW-1:0] ar,
                        input logic [ROWS-1:0][COLS-1:0][DW-1:0] ap);
        do begin
            @(negedge clk);
            in_valid = 1'b1; mode_b = mb; row_en = re; col_en = ce; kidx = k;
            k_first = kf; k_last = kl; act_row = ar; act_pe = ap;
            stall = ($urandom_range(99) < STALL_PCT);
        end while (stall);
        beats++;
    endtask

    // drain: ban beat rong cho toi khi moi ket qua da ra het
    task automatic drain;
        int n = 0;
        do begin
            @(negedge clk);
            in_valid = 1'b0; stall = 1'b0;
            n++;
            if (n > 100000) $fatal(1, "drain qua lau: con %0d beat chua ra", q.size());
        end while (q.size() != 0);
        repeat (LAT + 2) begin
            @(negedge clk);
            in_valid = 1'b0; stall = 1'b0;
        end
    endtask

    // ---------------- doc tep vector va chay ----------------
    string vec = "pe_array_reference/vectors/mac_core_vectors.txt";

    initial begin
        int fd, rc, row, ks, mb, k, kf, kl, azg, ang;
        int case_idx;
        logic [8*8-1:0]  cmd;
        logic [8*64-1:0] case_name;
        logic [7:0]      b8;
        logic [31:0]     b32;
        logic [ROWS-1:0] re;
        logic [COLS-1:0] ce;
        logic [COLS-1:0][DW-1:0]           wd;
        logic [ROWS-1:0][DW-1:0]           ar;
        logic [ROWS-1:0][COLS-1:0][DW-1:0] ap;
        exp_t e;
        bit done;

        done = 1'b0;
        void'($value$plusargs("VEC=%s", vec));
        fd = $fopen(vec, "r");
        if (fd == 0) $fatal(1, "khong mo duoc tep vector %s", vec);
        $display("Doc vector: %s", vec);

        repeat (3) @(negedge clk);
        rst = 1'b0;

        while (!done && !$feof(fd)) begin
            cmd = '0;
            rc = $fscanf(fd, "%s", cmd);
            if (rc != 1) break;

            if (cmd == "C") begin
                rc = $fscanf(fd, "%d %s", case_idx, case_name);
                cases++;
                $display("  ca %0d: %0s", case_idx, case_name);

            end else if (cmd == "W") begin
                rc = $fscanf(fd, "%d %d", row, ks);
                for (int c = 0; c < COLS; c++) begin
                    rc = $fscanf(fd, "%h", b8);
                    wd[c] = b8;
                end
                write_w(row, ks, wd);

            end else if (cmd == "D") begin
                drain;

            end else if (cmd == "B") begin
                rc = $fscanf(fd, "%d %h %h %d %d %d", mb, re, ce, k, kf, kl);
                // cong KHONG dung o che do nay bi nhoi rac
                for (int r = 0; r < ROWS; r++) begin
                    ar[r] = 8'($urandom);
                    for (int c = 0; c < COLS; c++) ap[r][c] = 8'($urandom);
                end
                if (mb == 0) begin
                    for (int r = 0; r < ROWS; r++) begin
                        rc = $fscanf(fd, "%h", b8);
                        ar[r] = b8;
                    end
                end else begin
                    for (int r = 0; r < ROWS; r++)
                        for (int c = 0; c < COLS; c++) begin
                            rc = $fscanf(fd, "%h", b8);
                            ap[r][c] = b8;
                        end
                end
                for (int c = 0; c < COLS; c++) begin
                    rc = $fscanf(fd, "%h", b32);
                    e.psum[c] = b32;
                end
                rc = $fscanf(fd, "%d %d", azg, ang);
                e.active = ZERO_GATE ? azg : ang;
                e.last   = kl;
                e.mask   = ce;
                q.push_back(e);             // ket qua ra theo dung thu tu beat
                send(mb, re, ce, k, kf, kl, ar, ap);

            end else if (cmd == "END") begin
                done = 1;

            end else begin
                $fatal(1, "lenh la trong tep vector: '%0s'", cmd);
            end
        end
        $fclose(fd);

        drain;
        if (q.size() != 0) begin
            errors++;
            $display("FAIL con %0d beat khong bao gio ra ket qua", q.size());
        end

        $display("tb_mac_core PIPE_MUL=%0d ZERO_GATE=%0d BYPASS=%0d: %0d ca, %0d beat, %0d beat da so",
                 PIPE_MUL, ZERO_GATE, BYPASS, cases, beats, checks);
        if (errors == 0 && checks == beats) $display("ALL TESTS PASSED");
        else                                $display("%0d ERROR(S)", errors);
        $finish;
    end

endmodule : tb_mac_core
