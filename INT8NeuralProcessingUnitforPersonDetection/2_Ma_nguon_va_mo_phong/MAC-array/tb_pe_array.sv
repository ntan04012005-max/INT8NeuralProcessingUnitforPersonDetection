// tb_pe_array.sv -- testbench tu kiem tra cho pe_array.sv
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Tham chieu doc lap: phep nhan '*' co dau cua SystemVerilog, tinh
//    col_sum[c] = SUM_r  act[r][c] * w[r][c][kidx]   (chi cac PE dang bat)
// khong dung Booth / Brent-Kung cua thiet ke.
//
// Cac phan kiem tra:
//   A. Ca bien do rong cot: (-128)x(-128) va (-128)x127 tren ca 16 hang
//      -> tong cot phai dung +262.144 va -260.096, khong tran 20 bit
//   B. Ngau nhien: trong so ngau nhien o ca 16 hang x 16 K-slot, beat ngau nhien
//      (kidx, row_en, col_en, nhieu activation bang 0), du lieu RAC o o bi tat
//   C. Nap lai trong so: moi vong ghi de vai (hang, slot) roi chay tiep
//   D. Ca chan: row_en = 0, col_en = 0, in_valid = 0 -> tong phai bang 0
// Moi phan deu chen stall ngau nhien. Ket qua mong doi di qua mot duong tre
// trong TB, chi tien len o cac chu ky stall = 0 giong DUT, nen moi beat duoc
// so dung mot lan tai dung do tre 2 + PIPE_MUL.
//
// ModelSim (chay trong thu muc MAC-array):
//   vlib work
//   vlog -sv ../common/npu_if_pkg.sv Booth_Encoder.v Partial_Products.v \
//            Partial_Products_Adder.v brentkung_adder.sv mac_unit.sv \
//            col_adder_tree.sv pe_array.sv tb_pe_array.sv
//   vsim -c tb_pe_array -do "run -all"
//   vsim -c tb_pe_array -gBYPASS=1 -do "run -all"   (kiem bypass OI-3: tong cot phai Y HET)
// KHONG dich chung voi pe_array_reference/ (trung ten module).
//
// Voi BYPASS = 1, i_in_zp = -128: duong tat cho dung gia tri phep nhan, nen tham
// chieu ref_sum() KHONG doi -- chay lai cung kich ban la chung minh bypass dung.
// Them kiem o_byp_cnt dung bang so PE di duong tat.

module tb_pe_array;

    import npu_if_pkg::*;

    parameter bit PIPE_MUL  = 1'b1;
    parameter bit ZERO_GATE = 1'b1;
    parameter bit BYPASS    = 1'b0;
    parameter int STALL_PCT = 20;

    localparam logic [DW-1:0] IN_ZP = 8'h80;      // -128, nhu moi lop cua VWW

    localparam int SUMW = 2*DW + $clog2(ROWS);   // 20
    localparam int CW   = $clog2(ROWS*COLS + 1); // 9
    localparam int LAT  = 2 + PIPE_MUL;          // 3

    // ---------------- tin hieu ----------------
    logic                              clk = 1'b0, rst = 1'b1, stall = 1'b0;
    logic                              w_we = 1'b0;
    logic [RW-1:0]                     w_row = '0;
    logic [KW-1:0]                     w_addr = '0, kidx = '0;
    logic [COLS-1:0][DW-1:0]           w_data = '0;
    logic                              in_valid = 1'b0;
    logic [ROWS-1:0]                   row_en = '0;
    logic [COLS-1:0]                   col_en = '0;
    logic [ROWS-1:0][COLS-1:0][DW-1:0] act = '0;
    logic [COLS-1:0][SUMW-1:0]         col_sum;
    logic [CW-1:0]                     active_cnt, byp_cnt;

    pe_array #(.PIPE_MUL(PIPE_MUL), .ZERO_GATE(ZERO_GATE), .BYPASS(BYPASS)) dut (
        .i_clk(clk), .i_reset(rst), .i_stall(stall),
        .i_w_we(w_we), .i_w_row(w_row), .i_w_addr(w_addr), .i_w_data(w_data),
        .i_in_valid(in_valid), .i_row_en(row_en), .i_col_en(col_en),
        .i_kidx(kidx), .i_act(act), .i_in_zp(IN_ZP),
        .o_col_sum(col_sum), .o_active_cnt(active_cnt), .o_byp_cnt(byp_cnt)
    );

    always #5 clk = ~clk;

    // ---------------- mo hinh tham chieu ----------------
    logic signed [DW-1:0] wref [0:ROWS-1][0:COLS-1][0:KT_DEPTH-1];

    int          exp_sum  [0:LAT-1][0:COLS-1];
    logic [CW-1:0] exp_cnt[0:LAT-1];
    logic [CW-1:0] exp_byp[0:LAT-1];
    bit          exp_live [0:LAT-1];          // 1 = co beat can so o tang nay

    int errors = 0, checks = 0, beats = 0, byp_total = 0;
    int max_seen = 0, min_seen = 0;
    logic signed [31:0] got;

    function automatic int ref_sum(input int c);
        int s = 0;
        for (int r = 0; r < ROWS; r++)
            if (in_valid && row_en[r] && col_en[c])
                s += int'($signed(act[r][c])) * int'(wref[r][c][kidx]);
        return s;
    endfunction

    function automatic logic [CW-1:0] ref_cnt();
        logic [CW-1:0] n = '0;
        for (int r = 0; r < ROWS; r++)
            for (int c = 0; c < COLS; c++)
                if (in_valid && row_en[r] && col_en[c] && !(ZERO_GATE && act[r][c] == '0))
                    n = n + 1'b1;
        return n;
    endfunction

    // so PE di duong tat: dang bat, khong bi gate, va (act == in_zp == -128 hoac w == 0)
    function automatic logic [CW-1:0] ref_byp();
        logic [CW-1:0] n = '0;
        if (BYPASS)
            for (int r = 0; r < ROWS; r++)
                for (int c = 0; c < COLS; c++)
                    if (in_valid && row_en[r] && col_en[c] && !(ZERO_GATE && act[r][c] == '0)
                        && (act[r][c] == IN_ZP || wref[r][c][kidx] == '0))
                        n = n + 1'b1;
        return n;
    endfunction

    // duong tre tham chieu: tien len o cung canh voi DUT (chu ky stall = 0)
    always @(posedge clk) begin
        if (!rst && !stall) begin
            for (int i = LAT-1; i > 0; i--) begin
                exp_live[i] <= exp_live[i-1];
                exp_cnt[i]  <= exp_cnt[i-1];
                exp_byp[i]  <= exp_byp[i-1];
                for (int c = 0; c < COLS; c++)
                    exp_sum[i][c] <= exp_sum[i-1][c];
            end
            exp_live[0] <= 1'b1;
            exp_cnt[0]  <= ref_cnt();
            exp_byp[0]  <= ref_byp();
            for (int c = 0; c < COLS; c++)
                exp_sum[0][c] <= ref_sum(c);
        end
    end

    // so sanh o canh xuong, khi moi thanh ghi da on dinh
    always @(negedge clk) begin
        if (!rst && exp_live[LAT-1]) begin
            checks++;
            for (int c = 0; c < COLS; c++) begin
                got = $signed(col_sum[c]);
                if (got !== exp_sum[LAT-1][c]) begin
                    errors++;
                    if (errors <= 10)
                        $display("FAIL t=%0t col_sum[%0d]=%0d, mong doi %0d",
                                 $time, c, got, exp_sum[LAT-1][c]);
                end
                if (exp_sum[LAT-1][c] > max_seen) max_seen = exp_sum[LAT-1][c];
                if (exp_sum[LAT-1][c] < min_seen) min_seen = exp_sum[LAT-1][c];
            end
            if (active_cnt !== exp_cnt[LAT-1]) begin
                errors++;
                if (errors <= 10)
                    $display("FAIL t=%0t active_cnt=%0d, mong doi %0d",
                             $time, active_cnt, exp_cnt[LAT-1]);
            end
            if (byp_cnt !== exp_byp[LAT-1]) begin
                errors++;
                if (errors <= 10)
                    $display("FAIL t=%0t byp_cnt=%0d, mong doi %0d",
                             $time, byp_cnt, exp_byp[LAT-1]);
            end
            byp_total += exp_byp[LAT-1];
        end
    end

    // ---------------- cac task kich thich (doi o canh xuong) ----------------
    task automatic write_w(input int row, input int slot, input logic [COLS-1:0][DW-1:0] data);
        @(negedge clk);
        in_valid = 1'b0; stall = 1'b0;
        w_we = 1'b1; w_row = row; w_addr = slot; w_data = data;
        for (int c = 0; c < COLS; c++)
            wref[row][c][slot] = data[c];     // chi beat hop le doc wref, ma luc nay khong co
        @(negedge clk);
        w_we = 1'b0;
    endtask

    task automatic write_slot_const(input int slot, input logic [DW-1:0] v);
        for (int r = 0; r < ROWS; r++)
            write_w(r, slot, {COLS{v}});
    endtask

    task automatic write_all_random;
        logic [COLS-1:0][DW-1:0] d;
        for (int r = 0; r < ROWS; r++)
            for (int s = 0; s < KT_DEPTH; s++) begin
                for (int c = 0; c < COLS; c++) d[c] = 8'($urandom);
                write_w(r, s, d);
            end
    endtask

    // dua mot beat cho toi khi duoc nhan (mot chu ky co stall = 0)
    task automatic send(input logic v,
                        input logic [ROWS-1:0][COLS-1:0][DW-1:0] a,
                        input logic [ROWS-1:0] re,
                        input logic [COLS-1:0] ce,
                        input int k);
        do begin
            @(negedge clk);
            in_valid = v; act = a; row_en = re; col_en = ce; kidx = k;
            stall = ($urandom_range(99) < STALL_PCT);
        end while (stall);
        beats++;
    endtask

    task automatic random_beat(input int zero_pct);
        logic [ROWS-1:0][COLS-1:0][DW-1:0] a;
        logic [ROWS-1:0] re;
        logic [COLS-1:0] ce;
        for (int r = 0; r < ROWS; r++)
            for (int c = 0; c < COLS; c++)
                a[r][c] = ($urandom_range(99) < zero_pct) ? 8'd0 : 8'($urandom);
        if ($urandom_range(2) == 0) re = '1;
        else for (int r = 0; r < ROWS; r++) re[r] = $urandom_range(1);
        if ($urandom_range(2) == 0) ce = '1;
        else for (int c = 0; c < COLS; c++) ce[c] = $urandom_range(1);
        send($urandom_range(9) != 0, a, re, ce, $urandom_range(KT_DEPTH-1));
    endtask

    task automatic drain;
        repeat (LAT + 2) begin
            @(negedge clk);
            in_valid = 1'b0; stall = 1'b0;
        end
    endtask

    // ---------------- kich ban ----------------
    logic [ROWS-1:0][COLS-1:0][DW-1:0] all_m128, all_p127;

    initial begin
        all_m128 = {ROWS*COLS{8'h80}};   // -128 o moi PE
        all_p127 = {ROWS*COLS{8'h7F}};   // +127 o moi PE

        repeat (3) @(negedge clk);
        rst = 1'b0;

        // A. ca bien do rong cot
        drain;
        write_slot_const(0, 8'h80);                 // w = -128
        write_slot_const(1, 8'h7F);                 // w = +127
        send(1'b1, all_m128, '1, '1, 0);            // 16 x (-128)(-128) = +262.144
        send(1'b1, all_m128, '1, '1, 1);            // 16 x (-128)(+127) = -260.096
        send(1'b1, all_p127, '1, '1, 1);            // 16 x (+127)(+127) = +258.064
        drain;
        $display("A. ca bien do rong cot xong (%0d loi)", errors);

        // B. ngau nhien
        write_all_random;
        for (int n = 0; n < 4000; n++)
            random_beat(30);
        drain;
        $display("B. 4000 beat ngau nhien xong (%0d loi)", errors);

        // C. nap lai mot phan trong so giua chung
        for (int round = 0; round < 20; round++) begin
            logic [COLS-1:0][DW-1:0] d;
            drain;
            repeat ($urandom_range(8, 1)) begin     // ghi de 1..8 o (hang, slot)
                for (int c = 0; c < COLS; c++) d[c] = 8'($urandom);
                write_w($urandom_range(ROWS-1), $urandom_range(KT_DEPTH-1), d);
            end
            for (int n = 0; n < 200; n++)
                random_beat(30);
        end
        drain;
        $display("C. 20 vong nap lai trong so xong (%0d loi)", errors);

        // D. ca chan: du lieu rac, tong phai bang 0
        send(1'b1, all_m128, '0, '1, 0);            // tat het hang
        send(1'b1, all_m128, '1, '0, 0);            // tat het cot
        send(1'b0, all_m128, '1, '1, 0);            // beat khong hop le
        drain;
        $display("D. ca chan xong (%0d loi)", errors);

        // ca bien phai thuc su duoc cham toi
        if (max_seen != 16*128*128) begin
            errors++;
            $display("FAIL chua cham ca bien duong: max tong cot = %0d, can %0d",
                     max_seen, 16*128*128);
        end
        if (min_seen != -16*128*127) begin
            errors++;
            $display("FAIL chua cham ca bien am: min tong cot = %0d, can %0d",
                     min_seen, -16*128*127);
        end

        if (BYPASS && byp_total == 0) begin
            errors++;
            $display("FAIL BYPASS = 1 nhung chua PE nao di duong tat -- chua kiem duoc bypass");
        end

        $display("tb_pe_array PIPE_MUL=%0d ZERO_GATE=%0d BYPASS=%0d: %0d beat, %0d lan so, tong cot tu %0d den %0d",
                 PIPE_MUL, ZERO_GATE, BYPASS, beats, checks, min_seen, max_seen);
        if (errors == 0) $display("ALL TESTS PASSED");
        else             $display("%0d ERROR(S)", errors);
        $finish;
    end

endmodule : tb_pe_array
