// tb_epilogue.sv -- testbench tu kiem tra cho epilogue.sv
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Tham chieu doc lap: epilogue_vectors.txt do check_epilogue_model.py sinh ra tu
// golden_model.requantize() (>= 1.000.000 bo, gom moi ca bien cua Muc 5.5.1).
// Tep da duoc doi chieu voi mo hinh bit-level truoc khi ghi.
//
// Dinh dang (thap phan co dau, rieng mask la hex):
//   P <out_zp> <act_min> <act_max> <bias_0> <m0_0> <n_0> ... <bias_15> <m0_15> <n_15>
//   B <mask> <acc_0> .. <acc_15> <exp_0> .. <exp_15>
//   END
//
// Kiem tra:
//   - moi vector ra: o_mask = mask, va o_data[c] = exp[c] o moi lan co mask = 1
//   - ket qua ra DUNG THU TU va KHONG MAT (hang doi, khong phu thuoc do tre)
//   - i_ready bat/tat ngau nhien (backpressure), co beat rong chen giua (bubble)
//   - khi bo doi thong luong: beat lien tiep phai duoc nhan moi chu ky
// Tham so lan va cau hinh lop chi doi sau khi pipeline rong, dung hop dong IF-4.
//
// ModelSim (chay trong thu muc MAC-array):
//   python check_epilogue_model.py --export      (neu chua co epilogue_vectors.txt)
//   vlib work
//   vlog -sv ../common/npu_if_pkg.sv epilogue.sv tb_epilogue.sv
//   vsim -c tb_epilogue -do "run -all"

module tb_epilogue;

    import npu_if_pkg::*;

    parameter int BP_PCT  = 30;   // % chu ky i_ready = 0
    parameter int GAP_PCT = 10;   // % beat co chu ky rong chen truoc

    localparam int LAT = 3;
    localparam int LW  = $clog2(COLS);

    // ---------------- tin hieu ----------------
    logic                         clk = 1'b0, rst = 1'b1;
    logic                         in_valid = 1'b0, in_ready;
    logic [COLS-1:0][PSUM_W-1:0]  acc = '0;
    logic [COLS-1:0]              mask = '0;
    logic                         pl_we = 1'b0;
    logic [LW-1:0]                pl_lane = '0;
    logic [PSUM_W-1:0]            pl_bias = '0;
    logic [M0_W-1:0]              pl_m0 = '0;
    logic [SH_W-1:0]              pl_shift = '0;
    logic [DW-1:0]                out_zp = '0, act_min = '0, act_max = '0;
    logic                         out_valid, out_ready = 1'b0;
    logic [COLS-1:0][DW-1:0]      out_data;
    logic [COLS-1:0]              out_mask;

    epilogue dut (
        .i_clk(clk), .i_reset(rst),
        .i_valid(in_valid), .o_ready(in_ready), .i_acc(acc), .i_mask(mask),
        .i_pl_we(pl_we), .i_pl_lane(pl_lane), .i_pl_bias(pl_bias),
        .i_pl_m0(pl_m0), .i_pl_shift(pl_shift),
        .i_out_zp(out_zp), .i_act_min(act_min), .i_act_max(act_max),
        .o_valid(out_valid), .i_ready(out_ready), .o_data(out_data), .o_mask(out_mask)
    );

    always #5 clk = ~clk;

    // backpressure ngau nhien phia sau
    always @(negedge clk)
        if (!rst) out_ready <= ($urandom_range(99) >= BP_PCT);

    // ---------------- hang doi ket qua mong doi ----------------
    typedef struct packed {
        logic [COLS-1:0]         mask;
        logic [COLS-1:0][DW-1:0] data;
    } exp_t;

    exp_t q[$];
    int errors = 0, checks = 0, lanes = 0, beats = 0, blocks = 0, bp_cycles = 0;

    // so sanh o canh len khi vector ra duoc nhan (o_valid & i_ready); DUT cap nhat
    // bang NBA nen o day doc dung gia tri dang duoc chuyen di
    always @(posedge clk) begin
        if (!rst) begin
            if (out_valid && !out_ready) bp_cycles++;
            if (out_valid && out_ready) begin
                exp_t e;
                if (q.size() == 0) begin
                    errors++;
                    if (errors <= 10) $display("FAIL t=%0t co ket qua ra nhung khong con vector nao cho", $time);
                end else begin
                    e = q.pop_front();
                    checks++;
                    if (out_mask !== e.mask) begin
                        errors++;
                        if (errors <= 10)
                            $display("FAIL t=%0t vector %0d o_mask=%h, mong doi %h", $time, checks, out_mask, e.mask);
                    end
                    for (int c = 0; c < COLS; c++)
                        if (e.mask[c]) begin
                            lanes++;
                            if (out_data[c] !== e.data[c]) begin
                                errors++;
                                if (errors <= 10)
                                    $display("FAIL t=%0t vector %0d lan %0d: o_data=%0d, mong doi %0d",
                                             $time, checks, c, $signed(out_data[c]), $signed(e.data[c]));
                            end
                        end
                end
            end
        end
    end

    // ---------------- cac task (doi tin hieu o canh xuong) ----------------
    task automatic drain;
        int n = 0;
        while (q.size() != 0) begin
            @(negedge clk);
            n++;
            if (n > 100000) $fatal(1, "drain qua lau: con %0d vector chua ra", q.size());
        end
        repeat (LAT + 1) @(negedge clk);
    endtask

    // dua mot vector cho toi khi duoc nhan (o_ready = 1 o canh len)
    task automatic send(input logic [COLS-1:0] m, input logic [COLS-1:0][PSUM_W-1:0] a);
        if ($urandom_range(99) < GAP_PCT) @(negedge clk);   // chen mot chu ky rong
        @(negedge clk);
        in_valid = 1'b1; acc = a; mask = m;
        #1;                                                 // cho i_ready / o_ready on dinh
        while (!in_ready) begin
            @(negedge clk);
            #1;
        end
        @(posedge clk);                                     // vector duoc nhan o canh nay
        #1;
        in_valid = 1'b0;
        beats++;
    endtask

    // ---------------- doc tep vector va chay ----------------
    string vec = "epilogue_vectors.txt";

    initial begin
        int fd, rc, v, zp, amn, amx;
        logic [8*8-1:0]               cmd;
        logic [COLS-1:0]              m;
        logic [COLS-1:0][PSUM_W-1:0]  a;
        int                           b_arr [0:COLS-1];
        int                           m_arr [0:COLS-1];
        int                           n_arr [0:COLS-1];
        exp_t                         e;
        bit                           done;

        done = 1'b0;
        void'($value$plusargs("VEC=%s", vec));
        fd = $fopen(vec, "r");
        if (fd == 0) $fatal(1, "khong mo duoc %s -- chay 'python check_epilogue_model.py --export' truoc", vec);
        $display("Doc vector: %s", vec);

        repeat (3) @(negedge clk);
        rst = 1'b0;

        while (!done && !$feof(fd)) begin
            cmd = '0;
            rc = $fscanf(fd, "%s", cmd);
            if (rc != 1) break;

            if (cmd == "P") begin
                rc = $fscanf(fd, "%d %d %d", zp, amn, amx);
                for (int c = 0; c < COLS; c++)
                    rc = $fscanf(fd, "%d %d %d", b_arr[c], m_arr[c], n_arr[c]);
                drain;                                  // hop dong: chi doi tham so khi rong
                @(negedge clk);
                out_zp = zp; act_min = amn; act_max = amx;
                for (int c = 0; c < COLS; c++) begin
                    pl_we = 1'b1; pl_lane = c;
                    pl_bias = b_arr[c]; pl_m0 = m_arr[c]; pl_shift = n_arr[c];
                    @(negedge clk);
                end
                pl_we = 1'b0;
                blocks++;

            end else if (cmd == "B") begin
                rc = $fscanf(fd, "%h", m);
                for (int c = 0; c < COLS; c++) begin
                    rc = $fscanf(fd, "%d", v);
                    a[c] = v;
                end
                for (int c = 0; c < COLS; c++) begin
                    rc = $fscanf(fd, "%d", v);
                    e.data[c] = v;
                end
                e.mask = m;
                q.push_back(e);                         // ket qua ra theo dung thu tu vector vao
                send(m, a);

            end else if (cmd == "END") begin
                done = 1'b1;

            end else begin
                $fatal(1, "lenh la trong tep vector: '%0s'", cmd);
            end
        end
        $fclose(fd);

        drain;
        if (q.size() != 0) begin
            errors++;
            $display("FAIL con %0d vector khong bao gio ra ket qua", q.size());
        end
        if (bp_cycles == 0) begin
            errors++;
            $display("FAIL backpressure chua tung xay ra -- chua kiem duoc duong stall");
        end

        $display("tb_epilogue: %0d khoi tham so, %0d vector, %0d lan da so, %0d chu ky bi backpressure",
                 blocks, beats, lanes, bp_cycles);
        if (errors == 0 && checks == beats) $display("ALL TESTS PASSED");
        else                                $display("%0d ERROR(S)", errors);
        $finish;
    end

endmodule : tb_epilogue
