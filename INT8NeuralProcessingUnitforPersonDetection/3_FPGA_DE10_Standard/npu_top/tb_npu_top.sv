// tb_npu_top.sv -- kiem thu tich hop A + B: chay TOAN MANG VWW, so tung lop voi TFLite that
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// 1. Nap npu_images.txt qua cong host: anh vao, Weight SRAM, Param SRAM, descriptor.
// 2. Xung i_start, chay 29 lop (conv1, 13 cap dw/pw, avgpool, FC) khong can can thiep.
// 3. Theo doi MOI lan ghi vao Activation SRAM trong luc chay: byte ghi ra thuoc lop
//    nao (o_layer) thi phai bang dung byte tuong ung trong tensor TFLite cua lop do,
//    nam dung vung ngo ra; het lop phai ghi du so byte.
// 4. Sau o_done: doc 2 logit FC qua cong host, so voi TFLite, in ket luan.
// In bang so chu ky tung lop va bo dem hieu nang cua A.
//
// ModelSim (trong thuc_hien/npu_top): xem npu_top/README hoac lenh trong bao cao.

module tb_npu_top;
    import npu_if_pkg::*;

    parameter int MAXL = 32;

    logic clk = 1'b0, rst = 1'b1;
    always #5 clk = ~clk;

    logic h_we = 1'b0, h_re = 1'b0; logic [1:0] h_sel = '0; logic [17:0] h_addr = '0;
    logic [31:0] h_wdata = '0, h_rdata;
    logic start = 1'b0, done, busy; logic [4:0] n_layers = '0, layer;
    logic [31:0] pf_beats, pf_active, pf_stall, pf_bypass;

    npu_top dut (.i_clk(clk), .i_reset(rst), .i_host_we(h_we), .i_host_re(h_re), .i_host_sel(h_sel),
                 .i_host_addr(h_addr), .i_host_wdata(h_wdata), .o_host_rdata(h_rdata), .i_start(start),
                 .i_n_layers(n_layers), .o_done(done), .o_busy(busy), .o_layer(layer),
                 .o_pf_beats(pf_beats), .o_pf_active(pf_active), .o_pf_stall(pf_stall), .o_pf_bypass(pf_bypass));

    // ---- ket qua mong doi tung lop ----
    string       lname [MAXL];
    int          lbase [MAXL], lnum [MAXL], loff [MAXL], lgot [MAXL], lerr [MAXL];
    longint      lstart [MAXL], lend [MAXL];
    byte         expb [$];
    int          nl = 0, logit0, logit1, errors = 0;
    longint      cyc = 0;

    always @(posedge clk) cyc++;

    // ---- theo doi moi lan ghi Activation SRAM ----
    always @(posedge clk) begin
        if (!rst && busy && dut.u_ctrl.act_we) begin
            int L, a, off;
            L = layer;
            for (int j = 0; j < 16; j++)
                if (dut.u_ctrl.act_wmask[j]) begin
                    a   = int'(dut.u_ctrl.act_waddr) * 16 + j;
                    off = a - lbase[L];
                    if (off < 0 || off >= lnum[L]) begin
                        lerr[L]++; errors++;
                        if (errors <= 12) $display("FAIL lop %0d (%0s): ghi ngoai vung ngo ra, byte %0d", L, lname[L], a);
                    end else begin
                        lgot[L]++;
                        if (dut.u_ctrl.act_wdata[j] !== expb[loff[L] + off]) begin
                            lerr[L]++; errors++;
                            if (errors <= 12)
                                $display("FAIL lop %0d (%0s) byte %0d: RTL %0d, TFLite %0d", L, lname[L], off,
                                         $signed(dut.u_ctrl.act_wdata[j]), expb[loff[L] + off]);
                        end
                    end
                end
        end
    end

    // ---- moc thoi gian tung lop ----
    logic [4:0] layer_q = '0; logic busy_q = 1'b0;
    longint last_wr = 0;
    always @(posedge clk) begin
        if (busy && (!busy_q || layer != layer_q)) begin
            lstart[layer] = cyc;
            $display("  [chu ky %0d] bat dau lop %0d (%0s)", cyc, layer, lname[layer]);
            last_wr = cyc;
        end
        if (busy && dut.u_ctrl.act_we) last_wr = cyc;
        // cho canh: lau khong co ket qua nao duoc ghi -> in trang thai roi dung
        if (busy && cyc - last_wr > 20000) begin
            $display("TREO o lop %0d (%0s), chu ky %0d: layer_ctrl st=%0d, addr_gen st=%0d, loader st=%0d,",
                     layer, lname[layer], cyc, dut.u_ctrl.u_lc.st, dut.u_ctrl.u_ag.st, dut.u_ctrl.u_ld.st);
            $display("     mac_idle=%0b bt_valid=%0b bt_ready=%0b ob_valid=%0b ob_ready=%0b, writeback da ghi %0d / %0d byte",
                     dut.mac_idle, dut.bt_valid, dut.bt_ready, dut.ob_valid, dut.ob_ready, lgot[layer], lnum[layer]);
            $display("     addr_gen oy=%0d ox=%0d kt=%0d frontier=%0d; writeback ct=%0d oy=%0d ox=%0d",
                     dut.u_ctrl.u_ag.oy, dut.u_ctrl.u_ag.ox, dut.u_ctrl.u_ag.kt, dut.u_ctrl.u_ag.frontier,
                     dut.u_ctrl.u_wb.ct, dut.u_ctrl.u_wb.oy, dut.u_ctrl.u_wb.ox);
            $fatal(1, "dung vi treo");
        end
        if (busy_q && (!busy || layer != layer_q)) lend[layer_q] = cyc;
        layer_q <= layer; busy_q <= busy;
    end

    task automatic host_wr(input int sel, input int addr, input logic [31:0] v);
        @(negedge clk); h_we = 1'b1; h_sel = sel; h_addr = addr; h_wdata = v;
    endtask

    initial begin
        int fd, rc, s, a, idx, nb, tmo, nh, remain;
        logic [31:0] v;
        logic [8*4-1:0] cmd; logic [8*16-1:0] nm;
        logic [7:0] b8;
        longint t_run;
        fd = $fopen("npu_images.txt", "r");
        if (fd == 0) $fatal(1, "khong mo duoc npu_images.txt (chay gen_npu_images.py truoc)");
        repeat (3) @(negedge clk); rst = 1'b0;
        nh = 0;
        while (!$feof(fd)) begin
            cmd = '0; rc = $fscanf(fd, "%s", cmd);
            if (rc != 1) break;
            if (cmd == "H") begin
                rc = $fscanf(fd, "%d %h %h", s, a, v); host_wr(s, a, v); nh++;
            end else if (cmd == "N") begin
                rc = $fscanf(fd, "%d", nb); n_layers = nb;
            end else if (cmd == "L") begin
                rc = $fscanf(fd, "%d %s %h %d", idx, nm, a, nb);
                lname[idx] = $sformatf("%0s", nm); lbase[idx] = a; lnum[idx] = nb; loff[idx] = expb.size();
                lgot[idx] = 0; lerr[idx] = 0; nl = idx + 1; remain = nb;
            end else if (cmd == "Y") begin                    // toi da 32 byte mong doi moi dong
                for (int i = 0; i < 32 && remain > 0; i++) begin
                    rc = $fscanf(fd, "%h", b8); expb.push_back(b8); remain--;
                end
            end else if (cmd == "F") rc = $fscanf(fd, "%d %d", logit0, logit1);
            else if (cmd == "END") break;
        end
        @(negedge clk); h_we = 1'b0;
        $display("Da nap %0d tu 32 bit qua cong host, %0d lop, %0d byte ket qua mong doi", nh, nl, expb.size());

        // ---- chay toan mang ----
        @(negedge clk); start = 1'b1;
        @(negedge clk); start = 1'b0;
        t_run = cyc; tmo = 0;
        while (!done) begin
            @(negedge clk);
            if (++tmo > 5000000) $fatal(1, "npu_top khong xong (dang o lop %0d)", layer);
        end
        t_run = cyc - t_run;

        // ---- doc 2 logit FC qua cong host ----
        @(negedge clk); h_re = 1'b1; h_sel = 2'd0; h_addr = lbase[nl - 1] / 4;
        @(negedge clk); h_re = 1'b0;
        v = h_rdata;

        $display("");
        $display("  %-3s %-8s %8s %8s %6s", "#", "lop", "byte", "chu ky", "lech");
        for (int i = 0; i < nl; i++) begin
            if (lgot[i] != lnum[i]) begin
                errors++; $display("FAIL lop %0d (%0s): ghi %0d / %0d byte", i, lname[i], lgot[i], lnum[i]);
            end
            $display("  %-3d %-8s %8d %8d %6d", i, lname[i], lnum[i], lend[i] - lstart[i], lerr[i]);
        end
        $display("");
        $display("Toan mang: %0d chu ky (%.2f ms o 50 MHz)", t_run, t_run / 50000.0);
        $display("Bo dem A: %0d beat, %0d PE nhan, %0d chu ky A cho B (stall), %0d PE di duong tat",
                 pf_beats, pf_active, pf_stall, pf_bypass);
        $display("Logit FC: RTL (%0d, %0d)   TFLite (%0d, %0d)   -> %s", $signed(v[7:0]), $signed(v[15:8]),
                 logit0, logit1, ($signed(v[15:8]) > $signed(v[7:0])) ? "CO NGUOI" : "KHONG CO NGUOI");
        if ($signed(v[7:0]) != logit0 || $signed(v[15:8]) != logit1) begin
            errors++; $display("FAIL logit khac TFLite");
        end
        if (errors == 0) $display("ALL TESTS PASSED");
        else $display("%0d ERROR(S)", errors);
        $finish;
    end

endmodule : tb_npu_top
