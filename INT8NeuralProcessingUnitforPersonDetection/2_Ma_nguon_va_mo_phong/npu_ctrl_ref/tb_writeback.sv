// tb_writeback.sv -- testbench cho writeback (IF-5 -> Activation SRAM)
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Tham chieu: wb_vectors.txt (export_ctrl_vectors.py). Activation SRAM that duoc
// dien san 0xA5. Moi ca: xung i_start, dua cac vector R (co chu ky trong ngau
// nhien), cho o_done, roi doc lai tung tu X: byte co bit mat na = 1 phai bang
// gia tri mong doi, byte con lai phai con 0xA5 (khong ghi lan sang).
// Phu cac ca dich byte: C_out = 8 (nua tu), 2 (FC), 32 / 48 (nhieu tile).

module tb_writeback;
    import npu_if_pkg::*, npu_ctrl_pkg::*;

    parameter int GAP_PCT = 30;

    logic clk = 1'b0, rst = 1'b1;
    always #5 clk = ~clk;

    logic start = 1'b0, done;
    desc_t desc = '0;
    logic ob_valid = 1'b0, ob_ready; logic [15:0][7:0] ob_data = '0; logic [15:0] ob_mask = '0;
    logic wb_we; logic [AW_ACT-1:0] wb_waddr; logic [15:0][7:0] wb_wdata; logic [15:0] wb_wmask;

    writeback dut (.i_clk(clk), .i_reset(rst), .i_start(start), .i_desc(desc), .o_done(done),
                   .i_ob_valid(ob_valid), .o_ob_ready(ob_ready), .i_ob_data(ob_data), .i_ob_mask(ob_mask),
                   .o_sram_we(wb_we), .o_sram_waddr(wb_waddr), .o_sram_wdata(wb_wdata), .o_sram_wmask(wb_wmask));

    // SRAM: cong ghi do TB (luc dien) hoac writeback dieu khien; cong doc cho TB
    logic tb_we = 1'b0, tb_re = 1'b0; logic [AW_ACT-1:0] tb_addr = '0; logic [15:0][7:0] rdata;
    act_sram u_mem (.i_clk(clk), .i_re(tb_re), .i_raddr(tb_addr), .o_rdata(rdata),
                    .i_we(wb_we | tb_we), .i_waddr(tb_we ? tb_addr : wb_waddr),
                    .i_wdata(tb_we ? {16{8'hA5}} : wb_wdata), .i_wmask(tb_we ? 16'hFFFF : wb_wmask));

    int errors = 0, nvec = 0, nwords = 0;

    initial begin
        int fd, rc, ncase;
        logic [8*4-1:0] cmd; logic [8*64-1:0] nm; logic [139:0] dv; int ctx;
        logic [7:0] b8; logic [15:0] m; logic [AW_ACT-1:0] wa; logic [15:0][7:0] eb;
        fd = $fopen("wb_vectors.txt", "r");
        if (fd == 0) $fatal(1, "khong mo duoc wb_vectors.txt");
        ncase = 0;
        repeat (3) @(negedge clk); rst = 1'b0;
        for (int i = 0; i < (1 << AW_ACT); i++) begin       // dien 0xA5
            @(negedge clk); tb_we = 1'b1; tb_addr = i;
        end
        @(negedge clk); tb_we = 1'b0;
        while (!$feof(fd)) begin
            cmd = '0; rc = $fscanf(fd, "%s", cmd);
            if (rc != 1) break;
            if (cmd == "C") rc = $fscanf(fd, "%s", nm);
            else if (cmd == "D") begin
                rc = $fscanf(fd, "%h %d", dv, ctx); desc = dv; ncase++;
                @(negedge clk); start = 1'b1;
                @(negedge clk); start = 1'b0;
            end else if (cmd == "R") begin
                rc = $fscanf(fd, "%h", m);
                for (int j = 0; j < 16; j++) begin rc = $fscanf(fd, "%h", b8); eb[j] = b8; end
                while ($urandom_range(99) < GAP_PCT) begin @(negedge clk); ob_valid = 1'b0; end
                @(negedge clk); ob_valid = 1'b1; ob_mask = m; ob_data = eb;   // doi o canh xuong
                while (!ob_ready) @(negedge clk);
                nvec++;
            end else if (cmd == "X") begin
                if (ob_valid) begin
                    @(negedge clk); ob_valid = 1'b0;
                    repeat (3) @(negedge clk);
                    if (!done) begin errors++; $display("FAIL [%0s] het vector nhung o_done = 0", nm); end
                end
                rc = $fscanf(fd, "%h %h", wa, m);
                for (int j = 0; j < 16; j++) begin rc = $fscanf(fd, "%h", b8); eb[j] = b8; end
                @(negedge clk); tb_re = 1'b1; tb_addr = wa;
                @(negedge clk); tb_re = 1'b0;
                nwords++;
                for (int j = 0; j < 16; j++)
                    if (rdata[j] !== (m[j] ? eb[j] : 8'hA5)) begin
                        errors++;
                        if (errors < 12) $display("FAIL [%0s] tu %h byte %0d = %h, mong doi %h", nm, wa, j,
                                                  rdata[j], m[j] ? eb[j] : 8'hA5);
                    end
            end else if (cmd == "E") $display("  ca %0d: %0s xong", ncase, nm);
            else if (cmd == "END") break;
        end
        $display("tb_writeback: %0d ca, %0d vector ghi, %0d tu SRAM da kiem", ncase, nvec, nwords);
        if (errors == 0) $display("ALL TESTS PASSED"); else $display("%0d ERROR(S)", errors);
        $finish;
    end

endmodule : tb_writeback
