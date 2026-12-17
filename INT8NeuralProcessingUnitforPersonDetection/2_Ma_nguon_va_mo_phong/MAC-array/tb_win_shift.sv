// tb_win_shift.sv -- testbench tu kiem tra cho win_shift.sv
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Tham chieu doc lap: win_shift_vectors.txt do export_win_shift_vectors.py sinh
// tu golden_model.mac_schedule() (act_pe mong doi cua tung beat depthwise),
// gom ca lop tong hop va dung kich thuoc 9 lop depthwise cua VWW, stride 1 va 2.
//
// Dinh dang (byte hex bu hai):
//   C <ten>
//   S <ncol> <col_en> <144 byte act_col> <144 byte act_pe mong doi>
//   A <ncol> <144 byte rac>            beat che do A: cua so phai giu nguyen
//   END
//
// Kiem tra o MOI chu ky beat dang duoc dua vao (ca chu ky bi stall):
//   - 9 hang dau cua o_act_pe dung bang golden o moi cot dang bat
//   - hang 9..15 bang 0
// Stall ngau nhien: khi beat chua duoc nhan, thanh ghi khong duoc tien len.
// Beat che do A chen giua mang du lieu rac va duoc nhan: neu cua so bi doi thi
// beat che do B ngay sau (dung lai cot cu) se sai -> bi bat.
//
// ModelSim (chay trong thu muc MAC-array):
//   python export_win_shift_vectors.py          (neu chua co win_shift_vectors.txt)
//   vlib work
//   vlog -sv ../common/npu_if_pkg.sv win_shift.sv tb_win_shift.sv
//   vsim -c tb_win_shift -do "run -all"

module tb_win_shift;

    import npu_if_pkg::*;

    parameter int STALL_PCT = 25;

    logic                              clk = 1'b0, rst = 1'b1;
    logic                              accept = 1'b0, mode_b = 1'b1;
    logic [1:0]                        ncol = 2'd3;
    logic [2:0][2:0][COLS-1:0][DW-1:0] act_col = '0;
    logic [ROWS-1:0][COLS-1:0][DW-1:0] act_pe;

    win_shift dut (
        .i_clk(clk), .i_reset(rst), .i_accept(accept), .i_mode_b(mode_b),
        .i_ncol(ncol), .i_act_col(act_col), .o_act_pe(act_pe)
    );

    always #5 clk = ~clk;

    int errors = 0, checks = 0, beats = 0, noise = 0, stalls = 0;

    // so 9 hang dau voi golden o cac cot dang bat, va hang 9..15 phai bang 0
    task automatic check(input logic [8:0][COLS-1:0][DW-1:0] want, input logic [COLS-1:0] ce);
        checks++;
        for (int t = 0; t < ROWS; t++)
            for (int c = 0; c < COLS; c++) begin
                if (t < 9 && ce[c] && act_pe[t][c] !== want[t][c]) begin
                    errors++;
                    if (errors <= 10)
                        $display("FAIL t=%0t beat %0d tap %0d kenh %0d: o_act_pe=%0d, mong doi %0d",
                                 $time, beats, t, c, $signed(act_pe[t][c]), $signed(want[t][c]));
                end
                if (t >= 9 && act_pe[t][c] !== '0) begin
                    errors++;
                    if (errors <= 10)
                        $display("FAIL t=%0t beat %0d hang %0d phai bang 0", $time, beats, t);
                end
            end
    endtask

    initial begin
        int fd, rc, nc;
        logic [8*8-1:0]                    cmd;
        logic [8*64-1:0]                   name;
        logic [7:0]                        b8;
        logic [COLS-1:0]                   ce;
        logic [2:0][2:0][COLS-1:0][DW-1:0] ac;
        logic [8:0][COLS-1:0][DW-1:0]      want;
        string                             vec;
        bit                                done;

        done = 1'b0;
        vec  = "win_shift_vectors.txt";
        void'($value$plusargs("VEC=%s", vec));
        fd = $fopen(vec, "r");
        if (fd == 0) $fatal(1, "khong mo duoc %s -- chay 'python export_win_shift_vectors.py' truoc", vec);

        repeat (3) @(negedge clk);
        rst = 1'b0;

        while (!done && !$feof(fd)) begin
            cmd = '0;
            rc = $fscanf(fd, "%s", cmd);
            if (rc != 1) break;

            if (cmd == "C") begin
                rc = $fscanf(fd, "%s", name);
                $display("  ca: %0s", name);

            end else if (cmd == "S" || cmd == "A") begin
                rc = $fscanf(fd, "%d", nc);
                if (cmd == "S") rc = $fscanf(fd, "%h", ce);
                for (int j = 0; j < 3; j++)
                    for (int kr = 0; kr < 3; kr++)
                        for (int c = 0; c < COLS; c++) begin
                            rc = $fscanf(fd, "%h", b8);
                            ac[j][kr][c] = b8;
                        end

                if (cmd == "A") begin                     // che do A: nhan ngay, cua so khong doi
                    @(negedge clk);
                    mode_b = 1'b0; ncol = nc; act_col = ac; accept = 1'b1;
                    @(posedge clk);
                    #1;
                    accept = 1'b0; mode_b = 1'b1;
                    noise++;
                end else begin
                    for (int t = 0; t < 9; t++)
                        for (int c = 0; c < COLS; c++) begin
                            rc = $fscanf(fd, "%h", b8);
                            want[t][c] = b8;
                        end
                    beats++;
                    @(negedge clk);
                    mode_b = 1'b1; ncol = nc; act_col = ac;
                    forever begin
                        accept = ($urandom_range(99) >= STALL_PCT);
                        #1;
                        check(want, ce);                   // dung ca khi dang stall
                        if (accept) break;
                        stalls++;
                        @(negedge clk);
                    end
                    @(posedge clk);                       // cua so chot o canh nay
                    #1;
                    accept = 1'b0;
                end

            end else if (cmd == "END") begin
                done = 1'b1;
            end else begin
                $fatal(1, "lenh la trong tep vector: '%0s'", cmd);
            end
        end
        $fclose(fd);

        if (stalls == 0) begin
            errors++;
            $display("FAIL stall chua tung xay ra -- chua kiem duoc duong giu cua so");
        end
        $display("tb_win_shift: %0d beat che do B, %0d beat che do A chen giua, %0d lan so, %0d chu ky stall",
                 beats, noise, checks, stalls);
        if (errors == 0) $display("ALL TESTS PASSED");
        else             $display("%0d ERROR(S)", errors);
        $finish;
    end

endmodule : tb_win_shift
