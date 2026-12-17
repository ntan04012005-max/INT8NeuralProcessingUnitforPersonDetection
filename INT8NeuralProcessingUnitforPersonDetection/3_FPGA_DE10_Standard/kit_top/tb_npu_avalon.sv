// tb_npu_avalon.sv -- kiem thu npu_avalon (vo boc cho kit) dung vai PC: ghi qua cong Avalon,
//                     bat start qua thanh ghi CTRL, doi STATUS.done, doc CYCLES / CHK_* / LOGITS
//                     va so voi kit_expected.txt (tinh tu dap an TFLite bang kit_checksum.py).
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Chay trong thu muc co npu_images.txt va kit_expected.txt.

module tb_npu_avalon;
    logic clk = 1'b0, rst = 1'b1;
    always #20 clk = ~clk;                       // 25 MHz nhu tren kit

    logic [22:0] address = '0;
    logic        read = 1'b0, write = 1'b0;
    logic [31:0] writedata = '0, readdata;
    logic        readdatavalid, waitrequest;
    logic        busy, done, person;
    logic [7:0]  l0, l1;
    logic [31:0] cycles;

    npu_avalon dut (.clk(clk), .reset(rst), .avs_address(address), .avs_read(read), .avs_write(write),
                    .avs_writedata(writedata), .avs_readdata(readdata), .avs_readdatavalid(readdatavalid),
                    .avs_waitrequest(waitrequest), .key_start(1'b0), .o_busy(busy), .o_done(done),
                    .o_person(person), .o_logit0(l0), .o_logit1(l1), .o_cycles(cycles));

    task automatic av_write(input logic [22:0] a, input logic [31:0] v);
        @(negedge clk); address = a; writedata = v; write = 1'b1;
        @(negedge clk); write = 1'b0;
    endtask

    task automatic av_read(input logic [22:0] a, output logic [31:0] v);
        @(negedge clk); address = a; read = 1'b1;
        @(negedge clk); read = 1'b0;
        while (!readdatavalid) @(negedge clk);
        v = readdata;
    endtask

    function automatic logic [22:0] reg_a(input int i);
        return 23'h400000 | 23'(i * 4);
    endfunction

    initial begin
        int fd, rc, s, a, nh, errors, n, e_sum, e_addr, e_nb, e_l0, e_l1;
        logic [31:0] v, st;
        logic [8*8-1:0] key;
        logic [8*4-1:0] cmd;
        errors = 0;
        // ---- dap an ----
        fd = $fopen("kit_expected.txt", "r");
        if (fd == 0) $fatal(1, "khong mo duoc kit_expected.txt (chay kit_checksum.py truoc)");
        rc = $fscanf(fd, "%s %d", key, e_sum);  rc = $fscanf(fd, "%s %d", key, e_addr);
        rc = $fscanf(fd, "%s %d", key, e_nb);   rc = $fscanf(fd, "%s %d %d", key, e_l0, e_l1);
        $fclose(fd);
        repeat (3) @(negedge clk); rst = 1'b0;
        av_read(reg_a(0), v);
        $display("ID = %h (mong doi 4e505531)", v);
        if (v !== 32'h4E505531) errors++;
        // ---- nap du lieu qua cua so SRAM (giong lenh "H sel addr value") ----
        fd = $fopen("npu_images.txt", "r");
        if (fd == 0) $fatal(1, "khong mo duoc npu_images.txt");
        nh = 0;
        while (!$feof(fd)) begin
            cmd = '0; rc = $fscanf(fd, "%s", cmd);
            if (rc != 1) break;
            if (cmd == "H") begin
                rc = $fscanf(fd, "%d %h %h", s, a, v);
                av_write({1'b0, 2'(s), 18'(a), 2'b00}, v); nh++;
            end else break;                        // het cac dong H (dong N, L, Y ... la dap an)
        end
        $fclose(fd);
        $display("Da ghi %0d tu 32 bit qua cong Avalon", nh);
        // ---- chay ----
        av_write(reg_a(1), {19'd0, 5'd29, 8'd1});
        n = 0;
        do begin av_read(reg_a(2), st); n++; end while (!st[1] && n < 1000000);
        av_read(reg_a(3), v);  $display("CYCLES   = %0d", v);
        av_read(reg_a(4), v);  $display("CHK_SUM  = %h  (mong doi %h)", v, e_sum);   if (v != e_sum)  errors++;
        av_read(reg_a(5), v);  $display("CHK_ADDR = %h  (mong doi %h)", v, e_addr);  if (v != e_addr) errors++;
        av_read(reg_a(6), v);  $display("NBYTES   = %0d  (mong doi %0d)", v, e_nb);  if (v != e_nb)   errors++;
        av_read(reg_a(7), v);
        $display("LOGITS   = (%0d, %0d)  (mong doi (%0d, %0d)) -> %s", $signed(v[7:0]), $signed(v[15:8]), e_l0, e_l1,
                 person ? "CO NGUOI" : "KHONG CO NGUOI");
        if ($signed(v[7:0]) != e_l0 || $signed(v[15:8]) != e_l1) errors++;
        av_read({1'b0, 2'd0, 18'(16'hFFF0 / 4), 2'b00}, v);           // doc logit qua cua so SRAM
        $display("SRAM[0xFFF0] = %h", v);
        if ($signed(v[7:0]) != e_l0 || $signed(v[15:8]) != e_l1) errors++;
        if (errors == 0) $display("ALL TESTS PASSED");
        else $display("%0d ERROR(S)", errors);
        $finish;
    end
endmodule : tb_npu_avalon
