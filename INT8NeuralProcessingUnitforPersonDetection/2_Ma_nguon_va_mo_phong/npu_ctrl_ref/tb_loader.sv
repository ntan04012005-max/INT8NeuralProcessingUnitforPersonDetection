// tb_loader.sv -- testbench cho loader (nap trong so IF-2 + tham so IF-4)
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Weight / Param SRAM la mo hinh trong TB (noi dung ngau nhien, tra du lieu tre
// 1 chu ky). Voi moi ca (descriptor, tile ct), chuoi ghi mong doi la:
//   IF-2: t = 0..KT-1, r = 0..15 : (hang r, slot t, Weight[w_base + (ct*KT + t)*16 + r])
//   IF-4: lan 0..15              : Param[p_base + ct*16 + lan] = {n, M0, bias}
// So tung lan ghi theo dung thu tu, dem du so lan, va o_done phai len sau lan ghi cuoi.

module tb_loader;
    import npu_if_pkg::*, npu_ctrl_pkg::*;

    logic clk = 1'b0, rst = 1'b1;
    always #5 clk = ~clk;

    logic start = 1'b0, done;
    logic [3:0] ct = '0;
    desc_t desc = '0;
    logic w_re, p_re; logic [AW_W-1:0] w_raddr; logic [AW_P-1:0] p_raddr;
    logic [15:0][7:0] w_rdata; logic [95:0] p_rdata;
    logic wl_we, pl_we; logic [3:0] wl_row, wl_ks, pl_lane; logic [15:0][7:0] wl_data;
    logic [31:0] pl_bias, pl_m0; logic [4:0] pl_shift;

    loader dut (.i_clk(clk), .i_reset(rst), .i_start(start), .i_ct(ct), .i_desc(desc), .o_done(done),
                .o_w_re(w_re), .o_w_raddr(w_raddr), .i_w_rdata(w_rdata),
                .o_p_re(p_re), .o_p_raddr(p_raddr), .i_p_rdata(p_rdata),
                .o_wl_we(wl_we), .o_wl_row(wl_row), .o_wl_kslot(wl_ks), .o_wl_data(wl_data),
                .o_pl_we(pl_we), .o_pl_lane(pl_lane), .o_pl_bias(pl_bias), .o_pl_m0(pl_m0),
                .o_pl_shift(pl_shift));

    logic [127:0] wm [0:(1 << AW_W) - 1];
    logic [95:0]  pm [0:(1 << AW_P) - 1];
    always_ff @(posedge clk) begin
        if (w_re) w_rdata <= wm[w_raddr];
        if (p_re) p_rdata <= pm[p_raddr];
    end

    int errors = 0, nw = 0, np = 0, exp_w = 0, exp_p = 0;
    int KT, wb, pb, c_ct;
    always @(posedge clk) if (!rst) begin
        if (wl_we) begin
            int t, r, a;
            t = nw / 16; r = nw % 16; a = wb + (c_ct * KT + t) * 16 + r;
            if (wl_row !== r[3:0] || wl_ks !== t[3:0] || wl_data !== wm[a]) begin
                errors++;
                if (errors < 10) $display("FAIL IF-2 lan %0d: hang %0d slot %0d (mong doi %0d %0d), du lieu %s",
                                          nw, wl_row, wl_ks, r, t, (wl_data === wm[a]) ? "dung" : "SAI");
            end
            nw++;
        end
        if (pl_we) begin
            logic [95:0] e;
            e = pm[pb + c_ct * 16 + np];
            if (pl_lane !== np[3:0] || pl_bias !== e[31:0] || pl_m0 !== e[63:32] || pl_shift !== e[68:64]) begin
                errors++;
                if (errors < 10) $display("FAIL IF-4 lan %0d", np);
            end
            if (nw != KT * 16) begin errors++; $display("FAIL tham so nap truoc khi xong trong so"); end
            np++;
        end
    end

    task automatic run_case(input string nm, input int kind, r, cin, cout, ct_i, wbase, pbase);
        int tmo;
        desc = '0; desc.kind = kind; desc.r = r; desc.s = r; desc.c_in = cin; desc.c_out = cout;
        desc.w_base = wbase; desc.p_base = pbase;
        KT = f_k_tiles(desc); wb = wbase; pb = pbase; c_ct = ct_i; ct = ct_i;
        nw = 0; np = 0;
        @(negedge clk); start = 1'b1;
        @(negedge clk); start = 1'b0;
        tmo = 0;
        while (!done) begin @(negedge clk); if (++tmo > 10000) $fatal(1, "loader treo"); end
        @(negedge clk);
        if (nw != KT * 16 || np != 16) begin
            errors++; $display("FAIL [%s] so lan ghi IF-2 = %0d (mong doi %0d), IF-4 = %0d (mong doi 16)", nm, nw, KT * 16, np);
        end
        exp_w += KT * 16; exp_p += 16;
        $display("  %-26s KT=%2d tile %2d: %4d hang trong so + 16 lan tham so", nm, KT, ct_i, nw);
    endtask

    initial begin
        for (int i = 0; i < (1 << AW_W); i++) wm[i] = {$urandom, $urandom, $urandom, $urandom};
        for (int i = 0; i < (1 << AW_P); i++) pm[i] = {$urandom, $urandom, $urandom};
        repeat (3) @(negedge clk); rst = 1'b0;
        run_case("conv1 K=27",            0, 3,   3,   8,  0,    0,    0);
        run_case("pw13 K=256, tile 15",   2, 1, 256, 256, 15, 1234,  100);
        run_case("dw K=9, tile 3",        1, 3,  64,  64,  3, 9000, 2000);
        run_case("fc K=256",              2, 1, 256,   2,  0, 13552, 2752);
        $display("tb_loader: %0d lan ghi trong so, %0d lan ghi tham so", exp_w, exp_p);
        if (errors == 0) $display("ALL TESTS PASSED"); else $display("%0d ERROR(S)", errors);
        $finish;
    end

endmodule : tb_loader
