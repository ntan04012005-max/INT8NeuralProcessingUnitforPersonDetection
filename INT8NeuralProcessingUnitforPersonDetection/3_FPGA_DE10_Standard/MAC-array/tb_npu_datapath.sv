// tb_npu_datapath.sv -- testbench tu kiem tra cho npu_datapath.sv (khoi top cua A)
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Testbench dong vai "stub cua B": doc tep vector do export_npu_datapath_vectors.py
// sinh, roi lai DUT qua dung bo cong IF-1 ... IF-6. Tham chieu doc lap: ket qua
// mong doi cua 29 lop VWW lay tu TFLite that (LiteRT, kernel tham chieu), cua
// cac ca tong hop lay tu conv2d_int8_fast + requantize cua golden model.
//
// Kiem tra:
//   - moi vector ket qua IF-5: dung gia tri tren cac kenh mask = 1, dung mask,
//     DUNG THU TU (hang doi), KHONG MAT (cuoi moi ca hang doi phai rong khi
//     o_mac_idle = 1), KHONG THUA (co ket qua khi hang doi rong la loi)
//   - o_ob_valid/o_ob_data/o_ob_mask giu nguyen khi B chua nhan (i_ob_ready = 0)
//   - bo dem IF-6 cuoi moi ca: o_pf_beats, o_pf_active, o_pf_bypass so voi tep;
//     o_pf_stall so voi so chu ky testbench tu dem (i_bt_valid = 1, o_bt_ready = 0)
//   - o_bt_ready, o_ob_valid, o_ob_data, o_ob_mask, o_mac_idle khong bao gio X sau reset
// Ap luc:
//   - i_ob_ready tat ngau nhien BP_PCT %, i_bt_valid ngat quang GAP_PCT %
//   - cong khong dung (act_col/ncol o che do A, act_row o che do B) va MOI cong
//     IF-3 khi i_bt_valid = 0 deu bi nhoi rac
//   - trong so dem, lan ngoai pham vi, kenh tat da chua rac san trong tep
// Cuoi moi ca in utilization, ti le duong tat va so chu ky / beat (thong luong).
//
// ModelSim (chay trong thu muc MAC-array):
//   vlib work
//   vlog -sv ../common/npu_if_pkg.sv Booth_Encoder.v Partial_Products.v \
//            Partial_Products_Adder.v brentkung_adder.sv mac_unit.sv \
//            col_adder_tree.sv pe_array.sv act_dist.sv mac_core.sv epilogue.sv \
//            win_shift.sv ob_fifo.sv npu_datapath.sv tb_npu_datapath.sv
//   vsim -c tb_npu_datapath -do "run -all"
//   tuy chon: -gBYPASS=0  -gZERO_GATE=0  -gOB_DEPTH=4  -gBP_PCT=0 -gGAP_PCT=0
//             +MAXCASE=6  (chi chay 6 ca tong hop dau, nhanh)
//             +FIRST=7    (bo qua cac ca truoc ca so 7, chi doc luot tep; dung de xem song mot lop)
//             +VEC=<tep>
// KHONG dich chung voi pe_array_reference/*.sv (trung ten module).

module tb_npu_datapath;

    import npu_if_pkg::*;

    parameter bit PIPE_MUL  = 1'b1;
    parameter bit ZERO_GATE = 1'b1;
    parameter bit BYPASS    = 1'b1;
    parameter int OB_DEPTH  = 16;
    parameter int BP_PCT    = 30;      // % chu ky B khong nhan ket qua
    parameter int GAP_PCT   = 10;      // % chu ky B khong co beat de gui

    localparam int PF_W = 32;

    // ---------------- tin hieu ----------------
    logic                              clk = 1'b0, rst = 1'b1;
    // IF-1
    logic                              cfg_load = 1'b0, cfg_mode_b = 1'b0;
    logic [DW-1:0]                     cfg_in_zp = '0, cfg_out_zp = '0, cfg_act_min = '0, cfg_act_max = '0;
    // IF-2
    logic                              wl_we = 1'b0;
    logic [RW-1:0]                     wl_row = '0;
    logic [KW-1:0]                     wl_kslot = '0;
    logic [COLS-1:0][DW-1:0]           wl_data = '0;
    // IF-3
    logic                              bt_valid = 1'b0, bt_ready;
    logic [ROWS-1:0]                   bt_row_en = '0;
    logic [COLS-1:0]                   bt_col_en = '0;
    logic [KW-1:0]                     bt_kslot = '0;
    logic                              bt_k_first = 1'b0, bt_k_last = 1'b0;
    logic [ROWS-1:0][DW-1:0]           bt_act_row = '0;
    logic [1:0]                        bt_ncol = '0;
    logic [2:0][2:0][COLS-1:0][DW-1:0] bt_act_col = '0;
    // IF-4
    logic                              pl_we = 1'b0;
    logic [$clog2(COLS)-1:0]           pl_lane = '0;
    logic [PSUM_W-1:0]                 pl_bias = '0;
    logic [M0_W-1:0]                   pl_m0 = '0;
    logic [SH_W-1:0]                   pl_shift = '0;
    // IF-5
    logic                              ob_valid, ob_ready = 1'b0;
    logic [COLS-1:0][DW-1:0]           ob_data;
    logic [COLS-1:0]                   ob_mask;
    // IF-6
    logic                              mac_idle, pf_clr = 1'b0;
    logic [PF_W-1:0]                   pf_beats, pf_active, pf_stall, pf_bypass;

    npu_datapath #(
        .PIPE_MUL(PIPE_MUL), .ZERO_GATE(ZERO_GATE), .BYPASS(BYPASS), .OB_DEPTH(OB_DEPTH), .PF_W(PF_W)
    ) dut (
        .i_clk(clk), .i_reset(rst),
        .i_cfg_load(cfg_load), .i_cfg_mode_b(cfg_mode_b), .i_cfg_in_zp(cfg_in_zp),
        .i_cfg_out_zp(cfg_out_zp), .i_cfg_act_min(cfg_act_min), .i_cfg_act_max(cfg_act_max),
        .i_wl_we(wl_we), .i_wl_row(wl_row), .i_wl_kslot(wl_kslot), .i_wl_data(wl_data),
        .i_bt_valid(bt_valid), .o_bt_ready(bt_ready), .i_bt_row_en(bt_row_en), .i_bt_col_en(bt_col_en),
        .i_bt_kslot(bt_kslot), .i_bt_k_first(bt_k_first), .i_bt_k_last(bt_k_last),
        .i_bt_act_row(bt_act_row), .i_bt_ncol(bt_ncol), .i_bt_act_col(bt_act_col),
        .i_pl_we(pl_we), .i_pl_lane(pl_lane), .i_pl_bias(pl_bias), .i_pl_m0(pl_m0), .i_pl_shift(pl_shift),
        .o_ob_valid(ob_valid), .i_ob_ready(ob_ready), .o_ob_data(ob_data), .o_ob_mask(ob_mask),
        .o_mac_idle(mac_idle), .i_pf_clr(pf_clr),
        .o_pf_beats(pf_beats), .o_pf_active(pf_active), .o_pf_stall(pf_stall), .o_pf_bypass(pf_bypass)
    );

    always #5 clk = ~clk;

    // ---------------- hang doi ket qua mong doi ----------------
    typedef struct packed {
        logic [COLS-1:0]         mask;
        logic [COLS-1:0][DW-1:0] data;
    } res_t;

    res_t q[$];
    int   errors = 0, checks = 0, extra = 0;
    longint cycles = 0;

    task automatic fail(input string msg);
        errors++;
        if (errors <= 15) $display("FAIL t=%0t %s", $time, msg);
    endtask

    // ---------------- phia nhan ket qua (B) + kiem tra IF-5 ----------------
    // Moi gia tri doi o canh xuong va giu toi canh len ke tiep: bat tay o canh
    // len = (o_ob_valid & i_ob_ready) nhin thay o canh xuong truoc do.
    logic                    held = 1'b0;
    logic [COLS-1:0][DW-1:0] held_data;
    logic [COLS-1:0]         held_mask;

    always @(negedge clk) begin
        if (rst) begin
            ob_ready = 1'b0;
            held     = 1'b0;
        end else begin
            cycles++;
            if ($isunknown({bt_ready, ob_valid, ob_data, ob_mask, mac_idle}))
                fail("cong ra IF-5 / IF-6 / o_bt_ready mang gia tri X");
            // ket qua dang treo phai giu nguyen
            if (held && (!ob_valid || ob_data !== held_data || ob_mask !== held_mask))
                fail("IF-5: ket qua doi hoac bien mat khi B chua nhan");

            ob_ready = ($urandom_range(99) >= BP_PCT);
            if (ob_valid && ob_ready) begin
                if (q.size() == 0) begin
                    extra++;
                    fail("IF-5: co ket qua nhung khong con beat k_last nao cho (thua ket qua)");
                end else begin
                    res_t e;
                    e = q.pop_front();
                    checks++;
                    if (ob_mask !== e.mask)
                        fail($sformatf("ket qua %0d: mask=%h, mong doi %h", checks, ob_mask, e.mask));
                    for (int c = 0; c < COLS; c++)
                        if (e.mask[c] && ob_data[c] !== e.data[c])
                            fail($sformatf("ket qua %0d kenh %0d: %0d, mong doi %0d",
                                           checks, c, $signed(ob_data[c]), $signed(e.data[c])));
                end
            end
            held      = ob_valid && !ob_ready;
            held_data = ob_data;
            held_mask = ob_mask;
        end
    end

    // ---------------- phia gui (B) ----------------
    int tb_beats = 0, tb_stall = 0;      // dem trong ca hien tai

    // tat moi xung ghi/nap; nhoi rac vao IF-3 khi khong co beat
    task automatic bus_idle;
        cfg_load = 1'b0; wl_we = 1'b0; pl_we = 1'b0; pf_clr = 1'b0;
        bt_valid = 1'b0;
        bt_row_en = $urandom; bt_col_en = $urandom; bt_kslot = $urandom;      // cat bit thap
        bt_k_first = 1'($urandom); bt_k_last = 1'($urandom); bt_ncol = 2'($urandom);
        for (int r = 0; r < ROWS; r++) bt_act_row[r] = 8'($urandom);
        for (int j = 0; j < 3; j++)
            for (int k = 0; k < 3; k++)
                for (int c = 0; c < COLS; c++) bt_act_col[j][k][c] = 8'($urandom);
    endtask

    task automatic tick_idle;
        @(negedge clk);
        bus_idle();
    endtask

    // cho o_mac_idle; luc do moi ket qua phai da duoc nhan het
    task automatic drain;
        int n = 0;
        tick_idle();
        while (!mac_idle) begin
            tick_idle();
            if (++n > 200000) $fatal(1, "drain qua lau: o_mac_idle khong len, con %0d ket qua cho", q.size());
        end
        if (q.size() != 0) begin
            fail($sformatf("o_mac_idle = 1 nhung con %0d ket qua chua ra (MAT ket qua)", q.size()));
            q.delete();
        end
    endtask

    // ---------------- doc tep vector va chay ----------------
    string vec = "npu_datapath_vectors.txt";

    initial begin
        int fd, rc, cidx, n_cases, max_case, kv, kf, kl, nc, lane, nsh, row, ks;
        int e_beats, e_azg, e_ang, e_bzg, e_bng, exp_act, exp_byp;
        longint case_start;
        logic [8*8-1:0]  cmd;
        logic [8*64-1:0] case_name;
        logic [7:0]      b8, mb, izp, ozp, amin, amax;
        logic [31:0]     b32, m32;
        logic [ROWS-1:0] re;
        logic [COLS-1:0] ce;
        res_t            e;
        bit              done, skipping;
        int              first_case;
        string           junk;

        done       = 1'b0;
        skipping   = 1'b0;
        n_cases    = 0;
        max_case   = 1 << 30;
        first_case = 0;
        void'($value$plusargs("VEC=%s", vec));
        void'($value$plusargs("MAXCASE=%d", max_case));
        void'($value$plusargs("FIRST=%d", first_case));
        fd = $fopen(vec, "r");
        if (fd == 0) $fatal(1, "khong mo duoc tep vector %s", vec);
        $display("Doc vector: %s  (BYPASS=%0d ZERO_GATE=%0d OB_DEPTH=%0d BP_PCT=%0d GAP_PCT=%0d)",
                 vec, BYPASS, ZERO_GATE, OB_DEPTH, BP_PCT, GAP_PCT);
        $display("  %-36s %7s %7s %6s %7s %7s", "ca", "beat", "chu ky", "util", "bypass", "stall");

        bus_idle();
        repeat (3) @(negedge clk);
        rst = 1'b0;
        case_start = 0;

        while (!done && !$feof(fd)) begin
            cmd = '0;
            rc = $fscanf(fd, "%s", cmd);
            if (rc != 1) break;
            if (skipping && cmd != "C" && cmd != "END") begin   // ca dang bo qua: doc het dong
                rc = $fgets(junk, fd);
                continue;
            end

            if (cmd == "C") begin
                rc = $fscanf(fd, "%d %s", cidx, case_name);
                skipping = (cidx < first_case);
                if (skipping) continue;
                if (n_cases == max_case) break;
                n_cases++;
                tb_beats = 0; tb_stall = 0;
                case_start = cycles;

            end else if (cmd == "D") begin
                drain();

            end else if (cmd == "G") begin           // IF-1
                rc = $fscanf(fd, "%h %h %h %h %h", mb, izp, ozp, amin, amax);
                tick_idle();
                cfg_load = 1'b1; cfg_mode_b = mb[0]; cfg_in_zp = izp;
                cfg_out_zp = ozp; cfg_act_min = amin; cfg_act_max = amax;

            end else if (cmd == "P") begin           // IF-4
                rc = $fscanf(fd, "%d %h %h %d", lane, b32, m32, nsh);
                tick_idle();
                pl_we = 1'b1; pl_lane = lane; pl_bias = b32; pl_m0 = m32; pl_shift = nsh;

            end else if (cmd == "W") begin           // IF-2
                rc = $fscanf(fd, "%d %d", row, ks);
                tick_idle();
                wl_we = 1'b1; wl_row = row; wl_kslot = ks;
                for (int c = 0; c < COLS; c++) begin
                    rc = $fscanf(fd, "%h", b8);
                    wl_data[c] = b8;
                end

            end else if (cmd == "B") begin           // IF-3
                rc = $fscanf(fd, "%h %h %d %d %d %d", re, ce, kv, kf, kl, nc);
                while ($urandom_range(99) < GAP_PCT) tick_idle();
                tick_idle();                         // rac o moi cong, roi ghi de cong dung
                bt_valid = 1'b1; bt_row_en = re; bt_col_en = ce; bt_kslot = kv;
                bt_k_first = kf[0]; bt_k_last = kl[0];
                if (cfg_mode_b) begin
                    bt_ncol = nc[1:0];
                    for (int j = 0; j < 3; j++)
                        for (int k = 0; k < 3; k++)
                            for (int c = 0; c < COLS; c++) begin
                                rc = $fscanf(fd, "%h", b8);
                                bt_act_col[j][k][c] = b8;
                            end
                end else begin
                    for (int r = 0; r < ROWS; r++) begin
                        rc = $fscanf(fd, "%h", b8);
                        bt_act_row[r] = b8;
                    end
                end
                // giu beat cho toi khi o_bt_ready = 1 (nhan o canh len ke tiep)
                while (!bt_ready) begin
                    tb_stall++;
                    @(negedge clk);
                end
                tb_beats++;

            end else if (cmd == "O") begin           // ket qua mong doi
                rc = $fscanf(fd, "%h", e.mask);
                for (int c = 0; c < COLS; c++) begin
                    rc = $fscanf(fd, "%h", b8);
                    e.data[c] = b8;
                end
                q.push_back(e);

            end else if (cmd == "E") begin           // IF-6 cuoi ca (da drain)
                rc = $fscanf(fd, "%d %d %d %d %d", e_beats, e_azg, e_ang, e_bzg, e_bng);
                exp_act = ZERO_GATE ? e_azg : e_ang;
                exp_byp = !BYPASS ? 0 : (ZERO_GATE ? e_bzg : e_bng);
                if (pf_beats !== e_beats || pf_beats !== tb_beats)
                    fail($sformatf("%0s: o_pf_beats=%0d, tep %0d, testbench gui %0d",
                                   case_name, pf_beats, e_beats, tb_beats));
                if (pf_active !== exp_act)
                    fail($sformatf("%0s: o_pf_active=%0d, mong doi %0d", case_name, pf_active, exp_act));
                if (pf_bypass !== exp_byp)
                    fail($sformatf("%0s: o_pf_bypass=%0d, mong doi %0d", case_name, pf_bypass, exp_byp));
                if (pf_stall !== tb_stall)
                    fail($sformatf("%0s: o_pf_stall=%0d, testbench dem %0d", case_name, pf_stall, tb_stall));
                $display("  %-36s %7d %7d %5.1f%% %6.1f%% %7d", case_name, e_beats, cycles - case_start,
                         100.0 * e_ang / (e_beats * ROWS * COLS),
                         100.0 * pf_bypass / ((pf_active == 0) ? 1 : pf_active), pf_stall);
                tick_idle();
                pf_clr = 1'b1;

            end else if (cmd == "END") begin
                done = 1;

            end else begin
                $fatal(1, "lenh la trong tep vector: '%0s'", cmd);
            end
        end
        $fclose(fd);

        drain();
        repeat (5) tick_idle();

        $display("tb_npu_datapath: %0d ca, %0d ket qua da so, %0d chu ky", n_cases, checks, cycles);
        if (errors == 0 && checks > 0 && extra == 0) $display("ALL TESTS PASSED");
        else                                          $display("%0d ERROR(S)", errors);
        $finish;
    end

endmodule : tb_npu_datapath
