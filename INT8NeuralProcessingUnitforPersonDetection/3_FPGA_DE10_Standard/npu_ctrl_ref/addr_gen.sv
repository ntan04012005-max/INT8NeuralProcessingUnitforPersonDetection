// addr_gen.sv -- sinh dong beat IF-3 cho mot tile cot (Muc 6.5, ban "dung truoc, nhanh sau")
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Thu tu beat: diem anh (oy, ox) quet theo hang, trong cung la K-tile (IF-3).
//
// CHE DO A (conv, pointwise, FC): voi moi diem anh, gom vector im2col dai
// K = r*s*C (thu tu (r, s, c)) vao bo dem stg[0..255]:
//   - stg duoc dien san in_zp (padding = in_zp, Muc 4)
//   - moi hang kernel rr la MOT doan byte lien tiep trong SRAM (cac cot hop le
//     cua cua so, du kenh) -> doc tung tu 16 byte, chep cac byte thuoc doan vao
//     dung vi tri k trong stg
//   - "frontier" = so phan tu dau cua stg da chot; beat kt duoc dua ra ngay khi
//     frontier >= min(K, 16*(kt+1)), nen phat beat chong len viec doc
//
// CHE DO B (depthwise 3x3, OI-4): line buffer giu 3 dong anh vao. Dau moi hang
// ra, nap cac dong con thieu (ghi de bank khong con dung). Moi diem anh gui
// ncol cot moi cua cua so: 3 o ox = 0, sau do = stride; cot j la cot
// (3 - ncol + j) cua cua so; o ngoai anh = in_zp. A dich cua so (win_shift).
// Yeu cau che do B: C = 8 hoac C chia het cho 16, W*C chia het cho 16, W*C <= 768.

module addr_gen
    import npu_if_pkg::*, npu_ctrl_pkg::*;
(
    input  logic                              i_clk,
    input  logic                              i_reset,
    input  logic                              i_start,     // xung: phat beat cua tile i_ct
    input  logic [3:0]                        i_ct,
    input  desc_t                             i_desc,
    output logic                              o_done,      // xung: da phat het beat cua tile

    output logic                              o_sram_re,
    output logic [AW_ACT-1:0]                 o_sram_raddr,
    input  logic [15:0][7:0]                  i_sram_rdata,

    output logic                              o_lb_we,
    output logic [1:0]                        o_lb_wbank,
    output logic [LB_AW-1:0]                  o_lb_waddr,
    output logic [15:0][7:0]                  o_lb_wdata,
    output logic                              o_lb_re,
    output logic [LB_AW-1:0]                  o_lb_raddr,
    input  logic [2:0][15:0][7:0]             i_lb_rdata,

    // IF-3
    output logic                              o_bt_valid,
    input  logic                              i_bt_ready,
    output logic [ROWS-1:0]                   o_bt_row_en,
    output logic [COLS-1:0]                   o_bt_col_en,
    output logic [KW-1:0]                     o_bt_kslot,
    output logic                              o_bt_k_first,
    output logic                              o_bt_k_last,
    output logic [ROWS-1:0][DW-1:0]           o_bt_act_row,
    output logic [1:0]                        o_bt_ncol,
    output logic [2:0][2:0][COLS-1:0][DW-1:0] o_bt_act_col
);

    typedef enum logic [3:0] {S_IDLE, S_APIX, S_ARUN, S_BROW, S_BLOAD, S_BLWAIT,
                              S_BCOL, S_BWAIT, S_BSEND, S_DONE} st_t;
    st_t st;

    // ---------------- thong so lop (chot khi i_start) ----------------
    desc_t d;
    logic [3:0]  ct;
    logic        mode_b;
    // [BAN KIT] do rong vua du (co dau) thay cho int 32 bit
    logic signed [10:0] H, W, C, HO, WO, K;
    logic signed [3:0]  S;
    logic signed [5:0]  KT;
    logic [15:0] col_en;

    logic [7:0]  oy, ox;
    logic        acc_beat;
    assign acc_beat = o_bt_valid && i_bt_ready;

    // =========================================================================
    // CHE DO A
    // =========================================================================
    // [BAN KIT] stg to chuc 16 hang x 16 lan: phan tu k o hang k/16, lan k%16
    logic [15:0][7:0] stg [0:15];
    logic [4:0] kt;                          // K-tile dang phat
    logic signed [11:0] frontier;            // so phan tu stg da chot

    // doan byte cua tung hang kernel (tinh to hop tu oy, ox)
    logic        n_sv [0:2];
    logic signed [19:0] n_sk [0:2], n_sa [0:2], n_sl [0:2];
    always_comb begin
        int iy, ix0, lo, hi;
        for (int rr = 0; rr < 3; rr++) begin
            iy  = int'(oy) * S + rr - int'(d.pad_t);
            ix0 = int'(ox) * S - int'(d.pad_l);
            lo  = (ix0 < 0) ? -ix0 : 0;
            hi  = (ix0 + int'(d.s) - 1 > W - 1) ? W - 1 - ix0 : int'(d.s) - 1;
            n_sv[rr] = (rr < int'(d.r)) && (iy >= 0) && (iy < H) && (lo <= hi);
            n_sk[rr] = (rr * int'(d.s) + lo) * C;                              // vi tri k dau doan
            n_sa[rr] = int'(d.act_in_base) + ((iy * W) + ix0 + lo) * C;          // dia chi byte dau doan
            n_sl[rr] = (hi - lo + 1) * C;                                      // so byte
        end
    end

    logic        sv [0:2];
    logic signed [19:0] sk [0:2], sa [0:2], sl [0:2];
    logic        iss_on;                     // con tu de doc
    logic [1:0]  iss_seg;
    logic signed [13:0] iss_word;
    logic        p1_v;                       // tu dang ve tu SRAM
    logic [1:0]  p1_seg;
    logic signed [13:0] p1_word;
    logic        gath_done;

    // doan hop le ke tiep sau doan i (3 = khong con)
    // [BAN KIT] viet khong vong lap (Quartus khong chap nhan vong co diem dau la bien); cung ket qua
    function automatic logic [1:0] next_seg(input int i, input logic v0, v1, v2);
        if (i < 0 && v0) return 2'd0;
        if (i < 1 && v1) return 2'd1;
        if (i < 2 && v2) return 2'd2;
        return 2'd3;
    endfunction

    // [BAN KIT] ghi stg bang cach XOAY 16 byte cua tu vua ve (thay 16 x 256 bo so sanh):
    // byte j cua tu nam o vi tri stg  wb_base + j  neu  wb_jlo <= j < wb_jhi
    logic signed [11:0] wb_base;
    logic [4:0]         wb_jlo, wb_jhi;
    logic [3:0]         wb_j   [0:15];         // lan b nhan byte nao cua tu
    logic               wb_ok  [0:15];
    logic [3:0]         wb_row [0:15];         // lan b ghi vao hang nao
    always_comb begin
        int t16, lo, hi;
        logic signed [11:0] pos;
        t16 = p1_word * 16 - sa[p1_seg];       // vi tri trong doan cua byte 0 cua tu
        wb_base = 12'(sk[p1_seg] + t16);
        lo = -t16;           if (lo < 0) lo = 0; if (lo > 16) lo = 16;
        hi = sl[p1_seg] - t16; if (hi < 0) hi = 0; if (hi > 16) hi = 16;
        wb_jlo = 5'(lo); wb_jhi = 5'(hi);
        for (int b = 0; b < 16; b++) begin
            wb_j[b]   = 4'(b) - wb_base[3:0];
            wb_ok[b]  = ({1'b0, wb_j[b]} >= wb_jlo) && ({1'b0, wb_j[b]} < wb_jhi);
            pos       = wb_base + 12'(wb_j[b]);
            wb_row[b] = pos[7:4];
        end
    end

    logic signed [11:0] kt_end;
    assign kt_end = ((int'(kt) + 1) * 16 < K) ? (int'(kt) + 1) * 16 : K;

    // =========================================================================
    // CHE DO B
    // =========================================================================
    logic signed [11:0] tag [0:2];           // dong anh bank dang giu (-1000 = trong)
    logic [1:0]  bank_of [0:2];              // hang kernel -> bank
    logic        kv [0:2];                   // hang kernel nam trong anh
    logic [1:0]  ld_bank;
    logic signed [11:0] ld_row, ld_word, rowwords;
    logic        lp_v;                       // tu line buffer dang ve
    logic signed [11:0] lp_word;
    logic [1:0]  ncol, jj;
    logic        cp_v;                       // cot dang doc tu line buffer
    logic [1:0]  cp_j;
    logic        cp_in;                      // cot nam trong anh
    logic [3:0]  cp_off;                     // vi tri byte cua kenh 0 trong tu
    logic [2:0][2:0][COLS-1:0][DW-1:0] act_col;

    // dong can cho hang ra oy, va dong thieu dau tien
    logic signed [11:0] need [0:2];
    logic need_ld;
    logic signed [11:0] need_row;
    logic [1:0] victim;
    always_comb begin
        logic present, used;
        need_ld = 1'b0; need_row = 0; victim = 2'd0;
        for (int k = 0; k < 3; k++) need[k] = int'(oy) * S - int'(d.pad_t) + k;
        for (int k = 2; k >= 0; k--) begin
            present = (tag[0] == need[k]) || (tag[1] == need[k]) || (tag[2] == need[k]);
            if (need[k] >= 0 && need[k] < H && !present) begin
                need_ld = 1'b1; need_row = need[k];
            end
        end
        for (int b = 2; b >= 0; b--) begin
            used = (tag[b] == need[0]) || (tag[b] == need[1]) || (tag[b] == need[2]);
            if (!used) victim = b[1:0];
        end
    end

    // cot j cua beat hien tai
    logic signed [11:0] col_ix;
    assign col_ix = int'(ox) * S - int'(d.pad_l) + (3 - int'(ncol)) + int'(jj);

    // =========================================================================
    always_ff @(posedge i_clk or posedge i_reset) begin
        if (i_reset) begin
            st <= S_IDLE; d <= '0; ct <= '0; mode_b <= 1'b0;
            H <= 0; W <= 0; C <= 0; S <= 1; HO <= 0; WO <= 0; K <= 0; KT <= 0; col_en <= '0;
            oy <= '0; ox <= '0; kt <= '0; frontier <= 0;
            iss_on <= 1'b0; iss_seg <= '0; iss_word <= 0; p1_v <= 1'b0; p1_seg <= '0; p1_word <= 0;
            gath_done <= 1'b0;
            for (int i = 0; i < 3; i++) begin
                sv[i] <= 1'b0; sk[i] <= 0; sa[i] <= 0; sl[i] <= 0;
                tag[i] <= -1000; bank_of[i] <= '0; kv[i] <= 1'b0;
            end
            ld_bank <= '0; ld_row <= 0; ld_word <= 0; rowwords <= 0; lp_v <= 1'b0; lp_word <= 0;
            ncol <= '0; jj <= '0; cp_v <= 1'b0; cp_j <= '0; cp_in <= 1'b0; cp_off <= '0;
            act_col <= '0;
        end else begin
            p1_v <= 1'b0; lp_v <= 1'b0; cp_v <= 1'b0;

            // ---- tu SRAM ve (che do A): chep byte vao stg, day frontier ----
            if (p1_v) begin
                for (int b = 0; b < 16; b++)
                    if (wb_ok[b]) stg[wb_row[b]][b] <= i_sram_rdata[wb_j[b]];
                frontier <= sk[p1_seg] + (((p1_word + 1) * 16 - sa[p1_seg] < sl[p1_seg]) ?
                                          (p1_word + 1) * 16 - sa[p1_seg] : sl[p1_seg]);
                if (!iss_on) begin gath_done <= 1'b1; end
            end
            if (gath_done) frontier <= K;

            // ---- tu SRAM ve (che do B): ghi vao line buffer (qua o_lb_*) ----
            // ---- cot line buffer ve (che do B): chot vao act_col ----
            if (cp_v)
                for (int kr = 0; kr < 3; kr++)
                    for (int c = 0; c < 16; c++)
                        act_col[cp_j][kr][c] <= (cp_in && kv[kr]) ?
                            i_lb_rdata[bank_of[kr]][(int'(cp_off) + c) & 15] : d.in_zp;

            case (st)
                S_IDLE: if (i_start) begin
                    d  <= i_desc; ct <= i_ct; mode_b <= (i_desc.kind == K_DW);
                    H  <= i_desc.h_in; W <= i_desc.w_in; C <= i_desc.c_in; S <= i_desc.stride;
                    HO <= f_h_out(i_desc); WO <= f_w_out(i_desc);
                    K  <= f_k_len(i_desc); KT <= f_k_tiles(i_desc);
                    col_en <= f_col_en(i_desc, i_ct);
                    oy <= '0; ox <= '0;
                    rowwords <= (int'(i_desc.w_in) * int'(i_desc.c_in)) / 16;
                    for (int i = 0; i < 3; i++) tag[i] <= -1000;   // moi tile: coi line buffer la trong
                    st <= (i_desc.kind == K_DW) ? S_BROW : S_APIX;
                end

                // ================= che do A =================
                S_APIX: begin
                    for (int t = 0; t < 16; t++) stg[t] <= {16{d.in_zp}};
                    for (int i = 0; i < 3; i++) begin
                        sv[i] <= n_sv[i]; sk[i] <= n_sk[i]; sa[i] <= n_sa[i]; sl[i] <= n_sl[i];
                    end
                    kt <= '0; frontier <= 0; gath_done <= 1'b0;
                    iss_seg <= next_seg(-1, n_sv[0], n_sv[1], n_sv[2]);
                    iss_on  <= (next_seg(-1, n_sv[0], n_sv[1], n_sv[2]) != 2'd3);
                    iss_word <= n_sa[next_seg(-1, n_sv[0], n_sv[1], n_sv[2]) % 3] / 16;
                    if (next_seg(-1, n_sv[0], n_sv[1], n_sv[2]) == 2'd3) gath_done <= 1'b1;
                    st <= S_ARUN;
                end
                S_ARUN: begin
                    if (iss_on) begin                     // doc mot tu
                        p1_v <= 1'b1; p1_seg <= iss_seg; p1_word <= iss_word;
                        if (iss_word == (sa[iss_seg] + sl[iss_seg] - 1) / 16) begin
                            logic [1:0] ns;
                            ns = next_seg(iss_seg, sv[0], sv[1], sv[2]);
                            if (ns == 2'd3) iss_on <= 1'b0;
                            else begin iss_seg <= ns; iss_word <= sa[ns] / 16; end
                        end else
                            iss_word <= iss_word + 1;
                    end
                    if (acc_beat) begin
                        if (int'(kt) == KT - 1) begin
                            if (int'(ox) == WO - 1) begin
                                ox <= '0;
                                if (int'(oy) == HO - 1) st <= S_DONE;
                                else begin oy <= oy + 8'd1; st <= S_APIX; end
                            end else begin ox <= ox + 8'd1; st <= S_APIX; end
                        end else
                            kt <= kt + 5'd1;
                    end
                end

                // ================= che do B =================
                S_BROW: begin                             // dau hang ra: nap dong thieu
                    if (need_ld) begin
                        ld_bank <= victim; ld_row <= need_row; ld_word <= 0;
                        st <= S_BLOAD;
                    end else begin
                        for (int k = 0; k < 3; k++) begin
                            kv[k] <= (need[k] >= 0) && (need[k] < H);
                            bank_of[k] <= (tag[1] == need[k]) ? 2'd1 : (tag[2] == need[k]) ? 2'd2 : 2'd0;
                        end
                        ncol <= 2'd3; jj <= '0;
                        st <= S_BCOL;
                    end
                end
                S_BLOAD: begin                            // mot tu moi chu ky
                    lp_v <= 1'b1; lp_word <= ld_word;
                    if (ld_word == rowwords - 1) begin
                        tag[ld_bank] <= -1000;            // dang ghi do
                        st <= S_BLWAIT;
                    end
                    ld_word <= ld_word + 1;
                end
                S_BLWAIT: begin                           // tu cuoi dang duoc ghi
                    tag[ld_bank] <= ld_row;
                    st <= S_BROW;
                end
                S_BCOL: begin                             // doc cot jj cua beat
                    cp_v   <= 1'b1; cp_j <= jj;
                    cp_in  <= (col_ix >= 0) && (col_ix < W);
                    cp_off <= (C == 8) ? 4'((col_ix & 1) * 8) : 4'd0;
                    if (jj == ncol - 2'd1) st <= S_BWAIT;
                    jj <= jj + 2'd1;
                end
                S_BWAIT: st <= S_BSEND;                   // cot cuoi dang duoc chot
                S_BSEND: if (acc_beat) begin
                    jj <= '0;
                    if (int'(ox) == WO - 1) begin
                        ox <= '0; ncol <= 2'd3;
                        if (int'(oy) == HO - 1) st <= S_DONE;
                        else begin oy <= oy + 8'd1; st <= S_BROW; end
                    end else begin
                        ox <= ox + 8'd1; ncol <= S[1:0]; st <= S_BCOL;
                    end
                end

                S_DONE: st <= S_IDLE;
                default: st <= S_IDLE;
            endcase
        end
    end

    // ---------------- cong SRAM / line buffer ----------------
    always_comb begin
        o_sram_re = 1'b0; o_sram_raddr = '0;
        if (st == S_ARUN && iss_on) begin
            o_sram_re = 1'b1; o_sram_raddr = iss_word;
        end else if (st == S_BLOAD) begin
            o_sram_re = 1'b1; o_sram_raddr = (int'(d.act_in_base) + ld_row * W * C) / 16 + ld_word;
        end
    end
    assign o_lb_we    = lp_v;
    assign o_lb_wbank = ld_bank;
    assign o_lb_waddr = lp_word;
    assign o_lb_wdata = i_sram_rdata;
    assign o_lb_re    = (st == S_BCOL) && (col_ix >= 0) && (col_ix < W);
    assign o_lb_raddr = (C == 8) ? (col_ix >>> 1) : col_ix * (C / 16) + int'(ct);

    assign o_done = (st == S_DONE);

    // ---------------- IF-3 ----------------
    always_comb begin
        o_bt_valid   = 1'b0;
        o_bt_row_en  = '0;
        o_bt_col_en  = col_en;
        o_bt_kslot   = '0;
        o_bt_k_first = 1'b1;
        o_bt_k_last  = 1'b1;
        o_bt_act_row = '0;
        o_bt_ncol    = '0;
        o_bt_act_col = '0;
        if (st == S_ARUN) begin
            o_bt_valid   = (frontier >= kt_end);
            o_bt_kslot   = kt[3:0];
            o_bt_k_first = (kt == 0);
            o_bt_k_last  = (int'(kt) == KT - 1);
            for (int r = 0; r < 16; r++) begin
                o_bt_row_en[r]  = (int'(kt) * 16 + r < K);
                o_bt_act_row[r] = stg[kt[3:0]][r];
            end
        end else if (st == S_BSEND) begin
            o_bt_valid   = 1'b1;
            o_bt_row_en  = 16'h01FF;                       // 9 tap
            o_bt_ncol    = ncol;
            o_bt_act_col = act_col;
        end
    end

endmodule : addr_gen
