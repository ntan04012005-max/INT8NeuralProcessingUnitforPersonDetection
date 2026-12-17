// LOI MAC: phan phoi activation + mang PE + cong theo cot + HANG PSUM 16 x INT32
// By: Huynh Trung Kien (hoan thien tu pe_array_reference/mac_core.sv)
`timescale 1ns / 1ps

//            i_act_row / i_act_pe
//                   |
//              act_dist   (che do A: phat theo hang / che do B: moi PE mot gia tri)
//                   |
//              pe_array   16 x 16 mac_unit + 16 cay cong cot  -> col_sum (20 bit)
//                   |
//              hang psum  psum[c] = (k_first ? 0 : psum[c]) + col_sum[c]  (32 bit)
//                   |
//              o_psum_valid o beat k_last -> epilogue (khong nam trong khoi nay)
//
// Bat bien cua Hinh 1: i_mode_b chi di toi act_dist. Mang PE, cay cong cot va
// hang psum la CUNG mot phan cung o ca hai che do.
//
// Mot beat = mot chu ky cua mang = (mot diem anh ra, mot tile cot, mot K-tile).
// Cac K-tile cua mot diem anh phai gui lien nhau, k_first o beat dau va k_last
// o beat cuoi; hang psum chi giu MOT diem anh. Chi ket qua o beat k_last moi
// hoan chinh: epilogue chi duoc chay khi o_psum_valid, khong chay tren tong do dang.
//
// Duong tre tin hieu di kem: {valid, k_first, k_last, col_en} di qua LAT tang
// thanh ghi de toi hang psum CUNG LUC voi col_sum cua chinh beat do.
//
// Bat tay: beat duoc nhan o canh len co i_in_valid = 1 va i_stall = 0. i_stall
// dong bang toan bo pipeline. o_psum_upd phat mot xung cho moi beat duoc nhan,
// sau 1 + LAT chu ky duoc nhan, kem gia tri psum moi; o_psum_valid danh dau
// k_last; o_psum_mask va o_active_cnt di cung beat do.
//
// Psum khong the tran: moi K-tile cong toi SUMW bit va co toi da KT_DEPTH K-tile,
// nen SUMW + clog2(KT_DEPTH) = 24 bit la du; kiem tra luc elaborate. Giu 32 bit
// vi Hinh 1 ghi INT32 va epilogue con cong bias toi khoang 2^30.

module mac_core
    import npu_if_pkg::*;
#(
    parameter bit PIPE_MUL  = 1'b1,
    parameter bit ZERO_GATE = 1'b1,
    parameter bit BYPASS    = 1'b0,                             // OI-3, mac dinh tat
    // suy ra tu npu_if_pkg, KHONG ghi de
    parameter int PW   = 2*DW,                                  // tich 16 bit
    parameter int SUMW = PW + ((ROWS > 1) ? $clog2(ROWS) : 0),  // tong cot 20 bit
    parameter int CW   = $clog2(ROWS*COLS + 1)                  // dem toi 256 -> 9 bit
) (
    input  logic                                 i_clk,
    input  logic                                 i_reset,      // bat dong bo, muc cao
    input  logic                                 i_stall,      // giu nguyen toan bo pipeline

    // nap trong so: mot hang PE, mot K-slot moi chu ky (noi thang xuong pe_array)
    input  logic                                 i_w_we,
    input  logic [RW-1:0]                        i_w_row,
    input  logic [KW-1:0]                        i_w_addr,
    input  logic [COLS-1:0][DW-1:0]              i_w_data,

    // mot beat
    input  logic                                 i_in_valid,
    input  logic                                 i_mode_b,     // 0 = che do A, 1 = che do B
    input  logic [ROWS-1:0]                      i_row_en,
    input  logic [COLS-1:0]                      i_col_en,
    input  logic [KW-1:0]                        i_kidx,
    input  logic                                 i_k_first,
    input  logic                                 i_k_last,
    input  logic [ROWS-1:0][DW-1:0]              i_act_row,    // che do A
    input  logic [ROWS-1:0][COLS-1:0][DW-1:0]    i_act_pe,     // che do B
    input  logic [DW-1:0]                        i_in_zp,      // zero-point vao (IF-1, chi dung khi BYPASS)

    // hang psum
    output logic [COLS-1:0][PSUM_W-1:0]          o_psum,       // co dau
    output logic                                 o_psum_upd,   // xung: psum vua cap nhat boi mot beat
    output logic                                 o_psum_valid, // xung: beat do la k_last, psum hoan chinh
    output logic [COLS-1:0]                      o_psum_mask,  // col_en cua beat tuong ung
    output logic [CW-1:0]                        o_active_cnt, // so PE thuc su nhan trong beat
    output logic [CW-1:0]                        o_byp_cnt     // so PE di duong tat (BYPASS) trong beat
);

    localparam int LAT = 2 + PIPE_MUL;                           // do tre cua pe_array
    localparam int KTB = (KT_DEPTH > 1) ? $clog2(KT_DEPTH) : 0;

    initial begin
        if (PSUM_W < SUMW + KTB)
            $fatal(1, "mac_core: PSUM_W=%0d khong chua du %0d K-tile cua tong cot %0d bit",
                   PSUM_W, KT_DEPTH, SUMW);
    end

    // ---------------- phan phoi activation ----------------
    logic [ROWS-1:0][COLS-1:0][DW-1:0] act;

    act_dist u_dist (
        .i_mode_b  (i_mode_b),
        .i_act_row (i_act_row),
        .i_act_pe  (i_act_pe),
        .o_act     (act)
    );

    // ---------------- mang PE + cay cong cot ----------------
    logic [COLS-1:0][SUMW-1:0] col_sum;
    logic [CW-1:0]             arr_active, arr_byp;

    pe_array #(.PIPE_MUL(PIPE_MUL), .ZERO_GATE(ZERO_GATE), .BYPASS(BYPASS)) u_array (
        .i_clk        (i_clk),
        .i_reset      (i_reset),
        .i_stall      (i_stall),
        .i_w_we       (i_w_we),
        .i_w_row      (i_w_row),
        .i_w_addr     (i_w_addr),
        .i_w_data     (i_w_data),
        .i_in_valid   (i_in_valid),
        .i_row_en     (i_row_en),
        .i_col_en     (i_col_en),
        .i_kidx       (i_kidx),
        .i_act        (act),
        .i_in_zp      (i_in_zp),
        .o_col_sum    (col_sum),
        .o_active_cnt (arr_active),
        .o_byp_cnt    (arr_byp)
    );

    // ---------------- tin hieu di kem beat ----------------
    // {valid, k_first, k_last, col_en} qua LAT tang, khop voi col_sum
    localparam int SBW = 3 + COLS;
    logic [SBW-1:0] sb [0:LAT-1];

    always_ff @(posedge i_clk or posedge i_reset) begin
        if (i_reset) begin
            for (int i = 0; i < LAT; i++) sb[i] <= '0;
        end else if (!i_stall) begin
            sb[0] <= {i_in_valid, i_k_first, i_k_last, i_col_en};
            for (int i = 1; i < LAT; i++) sb[i] <= sb[i-1];
        end
    end

    logic            sb_valid, sb_first, sb_last;
    logic [COLS-1:0] sb_col_en;
    assign {sb_valid, sb_first, sb_last, sb_col_en} = sb[LAT-1];

    // ---------------- hang psum: 16 bo tich luy INT32 ----------------
    logic [COLS-1:0][PSUM_W-1:0] psum_next;

    genvar c;
    generate
        for (c = 0; c < COLS; c = c + 1) begin : gen_acc
            logic [PSUM_W-1:0] a_in, b_in;
            logic              cout_unused;
            assign a_in = sb_first ? '0 : o_psum[c];                          // bat dau lai o k_first
            assign b_in = {{(PSUM_W-SUMW){col_sum[c][SUMW-1]}}, col_sum[c]};  // mo rong dau
            brentkung_adder #(.WIDTH(PSUM_W)) u_add (
                .a    (a_in),
                .b    (b_in),
                .cin  (1'b0),
                .sum  (psum_next[c]),
                .cout (cout_unused)
            );
        end
    endgenerate

    always_ff @(posedge i_clk or posedge i_reset) begin
        if (i_reset) begin
            o_psum       <= '0;
            o_psum_upd   <= 1'b0;
            o_psum_valid <= 1'b0;
            o_psum_mask  <= '0;
            o_active_cnt <= '0;
            o_byp_cnt    <= '0;
        end else begin
            o_psum_upd   <= 1'b0;           // moi beat dung mot xung, ke ca qua stall
            o_psum_valid <= 1'b0;
            if (!i_stall && sb_valid) begin
                o_psum       <= psum_next;
                o_psum_upd   <= 1'b1;
                o_psum_valid <= sb_last;
                o_psum_mask  <= sb_col_en;
                o_active_cnt <= arr_active;
                o_byp_cnt    <= arr_byp;
            end
        end
    end

endmodule : mac_core
