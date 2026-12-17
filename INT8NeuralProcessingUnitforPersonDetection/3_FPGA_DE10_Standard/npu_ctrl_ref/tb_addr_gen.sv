// tb_addr_gen.sv -- bo kiem dong beat cho addr_gen (kem act_sram + line_buffer that)
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Tham chieu: ag_vectors.txt (export_ctrl_vectors.py, tu golden_model.mac_schedule).
// Moi ca: nap anh vao Activation SRAM, xung i_start cho mot tile cot, roi so TUNG
// beat IF-3 voi hang doi mong doi (bo qua o bi tat, dung nhu Muc 6.9):
//   che do A: row_en, col_en, kslot, k_first, k_last, act_row cua cac hang bat
//   che do B: col_en, ncol, row_en = 0x1FF, act_col[j][kr][c] voi j < ncol, c < vc
// i_bt_ready bat/tat ngau nhien BP_PCT %; khi valid = 1 ma ready = 0 thi moi
// cong IF-3 phai giu nguyen. Het tile: o_done phai len va hang doi phai rong.
//
// ModelSim (trong thuc_hien/npu_ctrl_ref):
//   vlog -sv ../common/npu_if_pkg.sv npu_ctrl_pkg.sv ram_1r1w.sv act_sram.sv line_buffer.sv \
//            addr_gen.sv tb_addr_gen.sv
//   vsim -c tb_addr_gen -do "run -all"

module tb_addr_gen;
    import npu_if_pkg::*, npu_ctrl_pkg::*;

    parameter int BP_PCT = 30;

    logic clk = 1'b0, rst = 1'b1;
    always #5 clk = ~clk;

    // Activation SRAM: TB nap qua cong ghi, addr_gen doc qua cong doc
    logic               m_we = 1'b0;
    logic [AW_ACT-1:0]  m_waddr = '0;
    logic [15:0][7:0]   m_wdata = '0;
    logic               s_re;
    logic [AW_ACT-1:0]  s_raddr;
    logic [15:0][7:0]   s_rdata;
    act_sram u_mem (.i_clk(clk), .i_re(s_re), .i_raddr(s_raddr), .o_rdata(s_rdata),
                    .i_we(m_we), .i_waddr(m_waddr), .i_wdata(m_wdata), .i_wmask(16'hFFFF));

    logic lb_we, lb_re; logic [1:0] lb_wbank; logic [LB_AW-1:0] lb_waddr, lb_raddr;
    logic [15:0][7:0] lb_wdata; logic [2:0][15:0][7:0] lb_rdata;
    line_buffer u_lb (.i_clk(clk), .i_we(lb_we), .i_wbank(lb_wbank), .i_waddr(lb_waddr),
                      .i_wdata(lb_wdata), .i_re(lb_re), .i_raddr(lb_raddr), .o_rdata(lb_rdata));

    logic start = 1'b0, done;
    logic [3:0] ct = '0;
    desc_t desc = '0;
    logic bt_valid, bt_ready = 1'b0, bt_kf, bt_kl;
    logic [15:0] bt_re, bt_ce; logic [3:0] bt_ks; logic [15:0][7:0] bt_ar;
    logic [1:0] bt_nc; logic [2:0][2:0][15:0][7:0] bt_ac;

    addr_gen dut (
        .i_clk(clk), .i_reset(rst), .i_start(start), .i_ct(ct), .i_desc(desc), .o_done(done),
        .o_sram_re(s_re), .o_sram_raddr(s_raddr), .i_sram_rdata(s_rdata),
        .o_lb_we(lb_we), .o_lb_wbank(lb_wbank), .o_lb_waddr(lb_waddr), .o_lb_wdata(lb_wdata),
        .o_lb_re(lb_re), .o_lb_raddr(lb_raddr), .i_lb_rdata(lb_rdata),
        .o_bt_valid(bt_valid), .i_bt_ready(bt_ready), .o_bt_row_en(bt_re), .o_bt_col_en(bt_ce),
        .o_bt_kslot(bt_ks), .o_bt_k_first(bt_kf), .o_bt_k_last(bt_kl), .o_bt_act_row(bt_ar),
        .o_bt_ncol(bt_nc), .o_bt_act_col(bt_ac));

    typedef struct {
        bit mb; logic [15:0] re, ce; int ks; bit kf, kl; logic [15:0][7:0] ar;
        int nc; logic [2:0][2:0][15:0][7:0] ac;
    } exp_t;
    exp_t q[$];
    int errors = 0, checks = 0, beats_total = 0, cycles = 0;
    string cname;

    task automatic fail(input string m);
        errors++;
        if (errors <= 15) $display("FAIL t=%0t [%0s] %s", $time, cname, m);
    endtask

    // ---- phia A gia: nhan beat, so sanh ----
    bit held = 0;
    logic [15:0][7:0] h_ar; logic [2:0][2:0][15:0][7:0] h_ac; logic [15:0] h_re, h_ce; logic [3:0] h_ks;
    always @(negedge clk) begin
        if (!rst) begin
            cycles++;
            if (held && (!bt_valid || bt_ar !== h_ar || bt_ac !== h_ac || bt_re !== h_re ||
                         bt_ce !== h_ce || bt_ks !== h_ks))
                fail("IF-3: beat doi khi chua duoc nhan");
            bt_ready = ($urandom_range(99) >= BP_PCT);
            if (bt_valid && bt_ready) begin
                exp_t e; int vc;
                if (q.size() == 0) fail("co beat thua (hang doi rong)");
                else begin
                    e = q.pop_front(); checks++;
                    vc = 0; for (int c = 0; c < 16; c++) vc += e.ce[c];
                    if (bt_ce !== e.ce) fail($sformatf("beat %0d col_en=%h, mong doi %h", checks, bt_ce, e.ce));
                    if (!e.mb) begin
                        if (bt_re !== e.re || bt_ks !== e.ks[3:0] || bt_kf !== e.kf || bt_kl !== e.kl)
                            fail($sformatf("beat %0d row_en/kslot/kf/kl = %h/%0d/%0b/%0b, mong doi %h/%0d/%0b/%0b",
                                           checks, bt_re, bt_ks, bt_kf, bt_kl, e.re, e.ks, e.kf, e.kl));
                        for (int r = 0; r < 16; r++)
                            if (e.re[r] && bt_ar[r] !== e.ar[r])
                                fail($sformatf("beat %0d act_row[%0d]=%0d, mong doi %0d",
                                               checks, r, $signed(bt_ar[r]), $signed(e.ar[r])));
                    end else begin
                        if (bt_nc !== e.nc[1:0] || bt_re !== 16'h01FF || !bt_kf || !bt_kl || bt_ks !== 0)
                            fail($sformatf("beat %0d ncol=%0d (mong doi %0d) row_en=%h", checks, bt_nc, e.nc, bt_re));
                        for (int j = 0; j < 3; j++)
                            if (j < e.nc)
                                for (int kr = 0; kr < 3; kr++)
                                    for (int c = 0; c < 16; c++)
                                        if (c < vc && bt_ac[j][kr][c] !== e.ac[j][kr][c])
                                            fail($sformatf("beat %0d act_col[%0d][%0d][%0d]=%0d, mong doi %0d",
                                                checks, j, kr, c, $signed(bt_ac[j][kr][c]), $signed(e.ac[j][kr][c])));
                    end
                end
            end
            held = bt_valid && !bt_ready;
            h_ar = bt_ar; h_ac = bt_ac; h_re = bt_re; h_ce = bt_ce; h_ks = bt_ks;
        end
    end

    // ---- doc tep vector ----
    initial begin
        int fd, rc, n, ks, kf, kl, nc, ncase, cstart;
        logic [8*4-1:0] cmd;
        logic [8*64-1:0] nm;
        logic [139:0] dv;
        logic [7:0] b8;
        logic [15:0] re, ce;
        logic [AW_ACT-1:0] wa;
        exp_t e;
        string vec;

        vec = "ag_vectors.txt"; ncase = 0;
        void'($value$plusargs("VEC=%s", vec));
        fd = $fopen(vec, "r");
        if (fd == 0) $fatal(1, "khong mo duoc %s", vec);
        repeat (3) @(negedge clk);
        rst = 1'b0;
        while (!$feof(fd)) begin
            cmd = '0;
            rc = $fscanf(fd, "%s", cmd);
            if (rc != 1) break;
            if (cmd == "C") begin
                rc = $fscanf(fd, "%s", nm); cname = $sformatf("%0s", nm);
            end else if (cmd == "D") begin
                rc = $fscanf(fd, "%h %d", dv, n); desc = dv; ct = n;
            end else if (cmd == "M") begin
                rc = $fscanf(fd, "%h", wa);
                for (int j = 0; j < 16; j++) begin rc = $fscanf(fd, "%h", b8); m_wdata[j] = b8; end
                @(negedge clk); m_we = 1'b1; m_waddr = wa;
                @(negedge clk); m_we = 1'b0;
            end else if (cmd == "A") begin
                rc = $fscanf(fd, "%h %h %d %d %d", re, ce, ks, kf, kl);
                e.mb = 0; e.re = re; e.ce = ce; e.ks = ks; e.kf = kf; e.kl = kl;
                for (int r = 0; r < 16; r++) begin rc = $fscanf(fd, "%h", b8); e.ar[r] = b8; end
                q.push_back(e);
            end else if (cmd == "B") begin
                rc = $fscanf(fd, "%h %d", ce, nc);
                e.mb = 1; e.ce = ce; e.nc = nc;
                for (int j = 0; j < 3; j++) for (int kr = 0; kr < 3; kr++) for (int c = 0; c < 16; c++) begin
                    rc = $fscanf(fd, "%h", b8); e.ac[j][kr][c] = b8;
                end
                q.push_back(e);
            end else if (cmd == "E") begin
                int nexp, tmo;
                nexp = q.size(); beats_total += nexp; ncase++; cstart = cycles;
                @(negedge clk); start = 1'b1;
                @(negedge clk); start = 1'b0;
                tmo = 0;
                while (!done) begin
                    @(negedge clk);
                    if (++tmo > 2000000) $fatal(1, "[%0s] addr_gen khong xong", cname);
                end
                @(negedge clk);
                if (q.size() != 0) begin
                    fail($sformatf("o_done nhung con %0d beat chua phat", q.size())); q.delete();
                end
                $display("  %-30s %6d beat  %7d chu ky  (%.2f chu ky/beat)", cname, nexp,
                         cycles - cstart, real'(cycles - cstart) / nexp);
            end else if (cmd == "END") break;
        end
        $display("tb_addr_gen: %0d ca, %0d beat, %0d beat da so", ncase, beats_total, checks);
        if (errors == 0 && checks == beats_total) $display("ALL TESTS PASSED");
        else $display("%0d ERROR(S)", errors);
        $finish;
    end

endmodule : tb_addr_gen
