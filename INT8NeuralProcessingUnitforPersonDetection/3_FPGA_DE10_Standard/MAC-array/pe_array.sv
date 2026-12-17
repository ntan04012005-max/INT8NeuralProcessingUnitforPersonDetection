// MANG PE 16 x 16 + CONG DON THEO COT
// By: Huynh Trung Kien (hoan thien tu pe_array_reference/pe_array.sv)
`timescale 1ns / 1ps

// ROWS x COLS PE (mac_unit.sv). PE[r][c] nhan i_act[r][c] voi trong so nam yen
// trong PE; cot c cong ROWS tich cua minh trong cung chu ky (col_adder_tree.sv).
// Mang giong het nhau o ca hai che do anh xa: chi activation dua vao la khac
// (act_dist.sv).
//
// Nap trong so: moi chu ky mot hang PE, mot K-slot (i_w_row, i_w_addr, COLS byte).
// PE[r][c] chi nhan khi i_in_valid & i_row_en[r] & i_col_en[c]. Hang vuot qua K
// (7 hang thua cua depthwise 3x3, phan duoi cua K-tile cuoi) va cot vuot qua Cout
// bi chan, bat ke dau vao chua gi.
//
// Pipeline: S1 (toan hang PE) -> S2 (tich PE, neu PIPE_MUL) -> S3 (thanh ghi tong
// cot). Do tre tu ngo vao toi o_col_sum = 2 + PIPE_MUL chu ky duoc nhan.
// o_active_cnt (S3): so PE thuc su nhan trong beat do -> bo dem utilization.
// o_byp_cnt    (S3): so PE di duong tat (BYPASS, OI-3) trong beat do. Duong tat
//                    cho DUNG gia tri phep nhan, nen o_col_sum khong doi.

module pe_array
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
    input  logic                                 i_reset,     // bat dong bo, muc cao
    input  logic                                 i_stall,     // giu nguyen toan bo pipeline

    // nap trong so: mot hang PE, mot K-slot moi chu ky
    input  logic                                 i_w_we,
    input  logic [RW-1:0]                        i_w_row,
    input  logic [KW-1:0]                        i_w_addr,
    input  logic [COLS-1:0][DW-1:0]              i_w_data,

    // mot beat
    input  logic                                 i_in_valid,
    input  logic [ROWS-1:0]                      i_row_en,
    input  logic [COLS-1:0]                      i_col_en,
    input  logic [KW-1:0]                        i_kidx,
    input  logic [ROWS-1:0][COLS-1:0][DW-1:0]    i_act,       // tu act_dist
    input  logic [DW-1:0]                        i_in_zp,     // zero-point vao cua lop (chi dung khi BYPASS)

    output logic [COLS-1:0][SUMW-1:0]            o_col_sum,   // S3, co dau
    output logic [CW-1:0]                        o_active_cnt,// S3
    output logic [CW-1:0]                        o_byp_cnt    // S3
);

    logic [ROWS-1:0][COLS-1:0][PW-1:0] prod;
    logic [ROWS-1:0][COLS-1:0]         gated, byp;

    genvar r, c;
    generate
        for (r = 0; r < ROWS; r = r + 1) begin : gen_row
            for (c = 0; c < COLS; c = c + 1) begin : gen_col
                mac_unit #(
                    .WIDTH(DW), .KT_DEPTH(KT_DEPTH),
                    .PIPE_MUL(PIPE_MUL), .ZERO_GATE(ZERO_GATE), .BYPASS(BYPASS)
                ) u_pe (
                    .clk       (i_clk),
                    .reset     (i_reset),
                    .stall     (i_stall),
                    .w_we      (i_w_we & (i_w_row == r)),
                    .w_addr    (i_w_addr),
                    .w_data    (i_w_data[c]),
                    .in_en     (i_in_valid & i_row_en[r] & i_col_en[c]),
                    .act_in    (i_act[r][c]),
                    .kidx      (i_kidx),
                    .in_zp     (i_in_zp),
                    .prod_out  (prod[r][c]),
                    .gated_out (gated[r][c]),
                    .byp_out   (byp[r][c])
                );
            end
        end

        // cay cong theo cot
        for (c = 0; c < COLS; c = c + 1) begin : gen_colsum
            logic [ROWS-1:0][PW-1:0] col_prod;
            logic [SUMW-1:0]         col_sum_d;
            for (r = 0; r < ROWS; r = r + 1) begin : gen_tr
                assign col_prod[r] = prod[r][c];
            end
            col_adder_tree #(.N(ROWS), .IN_W(PW), .OUT_W(SUMW)) u_tree (
                .i_in  (col_prod),
                .o_sum (col_sum_d)
            );
            always_ff @(posedge i_clk or posedge i_reset) begin
                if (i_reset)
                    o_col_sum[c] <= '0;
                else if (!i_stall)
                    o_col_sum[c] <= col_sum_d;
            end
        end
    endgenerate

    // so PE thuc su nhan, va so PE di duong tat, trong beat nay
    logic [CW-1:0] active_d, byp_d;
    always_comb begin
        active_d = '0;
        byp_d    = '0;
        for (int i = 0; i < ROWS; i++)
            for (int j = 0; j < COLS; j++) begin
                active_d = active_d + {{(CW-1){1'b0}}, ~gated[i][j]};
                byp_d    = byp_d    + {{(CW-1){1'b0}},  byp[i][j]};
            end
    end

    always_ff @(posedge i_clk or posedge i_reset) begin
        if (i_reset) begin
            o_active_cnt <= '0;
            o_byp_cnt    <= '0;
        end else if (!i_stall) begin
            o_active_cnt <= active_d;
            o_byp_cnt    <= byp_d;
        end
    end

endmodule : pe_array
