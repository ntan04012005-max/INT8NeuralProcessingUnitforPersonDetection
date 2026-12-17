// tb_pool_unit.sv -- testbench cho pool_unit (average pool INT8, kind = 3)
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Tham chieu: pool_vectors.txt, ket qua cua golden_model.avg_pool2d_int8() (chep
// TFLite reference). Nap anh vao Activation SRAM that, chay pool_unit, doc lai
// tung tu ket qua X va so tung byte.

module tb_pool_unit;
    import npu_if_pkg::*, npu_ctrl_pkg::*;

    logic clk = 1'b0, rst = 1'b1;
    always #5 clk = ~clk;

    logic start = 1'b0, done;
    desc_t desc = '0;
    logic p_re, p_we; logic [AW_ACT-1:0] p_raddr, p_waddr; logic [15:0][7:0] p_wdata; logic [15:0] p_wmask;
    logic tb_we = 1'b0, tb_re = 1'b0; logic [AW_ACT-1:0] tb_addr = '0; logic [15:0][7:0] tb_wdata = '0;
    logic [15:0][7:0] rdata;

    act_sram u_mem (.i_clk(clk), .i_re(p_re | tb_re), .i_raddr(tb_re ? tb_addr : p_raddr), .o_rdata(rdata),
                    .i_we(p_we | tb_we), .i_waddr(tb_we ? tb_addr : p_waddr),
                    .i_wdata(tb_we ? tb_wdata : p_wdata), .i_wmask(tb_we ? 16'hFFFF : p_wmask));
    pool_unit dut (.i_clk(clk), .i_reset(rst), .i_start(start), .i_desc(desc), .o_done(done),
                   .o_sram_re(p_re), .o_sram_raddr(p_raddr), .i_sram_rdata(rdata),
                   .o_sram_we(p_we), .o_sram_waddr(p_waddr), .o_sram_wdata(p_wdata), .o_sram_wmask(p_wmask));

    int errors = 0, nval = 0;
    initial begin
        int fd, rc, ncase, ctx, tmo; bit ran;
        logic [8*4-1:0] cmd; logic [8*64-1:0] nm; logic [139:0] dv;
        logic [7:0] b8; logic [15:0] m; logic [AW_ACT-1:0] wa; logic [15:0][7:0] eb;
        fd = $fopen("pool_vectors.txt", "r");
        if (fd == 0) $fatal(1, "khong mo duoc pool_vectors.txt");
        ncase = 0;
        repeat (3) @(negedge clk); rst = 1'b0;
        while (!$feof(fd)) begin
            cmd = '0; rc = $fscanf(fd, "%s", cmd);
            if (rc != 1) break;
            if (cmd == "C") begin rc = $fscanf(fd, "%s", nm); ran = 0; end
            else if (cmd == "D") begin rc = $fscanf(fd, "%h %d", dv, ctx); desc = dv; ncase++; end
            else if (cmd == "M") begin
                rc = $fscanf(fd, "%h", wa);
                for (int j = 0; j < 16; j++) begin rc = $fscanf(fd, "%h", b8); tb_wdata[j] = b8; end
                @(negedge clk); tb_we = 1'b1; tb_addr = wa;
                @(negedge clk); tb_we = 1'b0;
            end else if (cmd == "X") begin
                if (!ran) begin
                    @(negedge clk); start = 1'b1;
                    @(negedge clk); start = 1'b0;
                    tmo = 0;
                    while (!done) begin @(negedge clk); if (++tmo > 100000) $fatal(1, "pool treo"); end
                    repeat (2) @(negedge clk);
                    ran = 1;
                end
                rc = $fscanf(fd, "%h %h", wa, m);
                for (int j = 0; j < 16; j++) begin rc = $fscanf(fd, "%h", b8); eb[j] = b8; end
                @(negedge clk); tb_re = 1'b1; tb_addr = wa;
                @(negedge clk); tb_re = 1'b0;
                for (int j = 0; j < 16; j++) begin
                    nval++;
                    if (rdata[j] !== eb[j]) begin
                        errors++;
                        if (errors < 12) $display("FAIL [%0s] tu %h kenh %0d = %0d, mong doi %0d", nm, wa, j,
                                                  $signed(rdata[j]), $signed(eb[j]));
                    end
                end
            end else if (cmd == "E") $display("  ca %0d: %0s xong", ncase, nm);
            else if (cmd == "END") break;
        end
        $display("tb_pool_unit: %0d ca, %0d gia tri da so", ncase, nval);
        if (errors == 0) $display("ALL TESTS PASSED"); else $display("%0d ERROR(S)", errors);
        $finish;
    end

endmodule : tb_pool_unit
