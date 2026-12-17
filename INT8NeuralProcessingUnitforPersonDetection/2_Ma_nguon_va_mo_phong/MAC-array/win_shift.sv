// THANH GHI DICH CUA SO 3x3 (che do B / depthwise) -- quyet dinh OI-4: dat o phia A
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Nam TREN mac_core (trong npu_datapath). Bien IF-3 rut gon thanh act_pe day du
// cho mac_core, nen mac_core va bo vector cua no giu nguyen.
//
// Khi cua so truot sang phai, chi co cot moi la can gui sang:
//   i_ncol = 1  (stride 1)     : win = {win[1], win[2], col_new[0]}
//   i_ncol = 2  (stride 2)     : win = {win[2], col_new[0], col_new[1]}
//   i_ncol = 3  (dau dong ra,  : win = {col_new[0], col_new[1], col_new[2]}
//               hoac tile moi)
// (win[0] la cot TRAI cua cua so). B da chen san padding = in_zp vao cot moi,
// nen khoi nay KHONG can biet bien anh.
//
// Thu tu tap (khop golden_model.mac_schedule, window.reshape theo (r, s)):
//   tap t = hang_kernel * 3 + cot_kernel,   o_act_pe[t][c] = win[cot_kernel][hang_kernel][c]
// Hang 9..15 cua o_act_pe = 0 (row_en da tat cac hang nay).
//
// Khong them do tre: cua so moi duoc tinh to hop va dua thang toi mac_core trong
// cung chu ky; chi CHOT vao thanh ghi khi beat that su duoc nhan (i_accept) va
// dang o che do B. Khi stall, thanh ghi dung yen va B giu nguyen du lieu, nen
// ngo ra cung dung yen.

module win_shift
    import npu_if_pkg::*;
(
    input  logic                              i_clk,
    input  logic                              i_reset,     // bat dong bo, muc cao
    input  logic                              i_accept,    // beat duoc nhan o canh len nay
    input  logic                              i_mode_b,    // chi che do B moi cap nhat cua so
    input  logic [1:0]                        i_ncol,      // so cot moi: 1, 2 hoac 3
    input  logic [2:0][2:0][COLS-1:0][DW-1:0] i_act_col,   // [cot moi][hang kernel][kenh]
    output logic [ROWS-1:0][COLS-1:0][DW-1:0] o_act_pe     // toi mac_core
);

    // win[j][kr][c]: cot j cua cua so (0 = trai), hang kernel kr, kenh c
    logic [2:0][2:0][COLS-1:0][DW-1:0] win, win_next;

    always_comb begin
        win_next = win;
        case (i_ncol)
            2'd1: begin                               // stride 1
                win_next[0] = win[1];
                win_next[1] = win[2];
                win_next[2] = i_act_col[0];
            end
            2'd2: begin                               // stride 2
                win_next[0] = win[2];
                win_next[1] = i_act_col[0];
                win_next[2] = i_act_col[1];
            end
            default: begin                            // 3: nap lai ca cua so (0 khong dung)
                win_next[0] = i_act_col[0];
                win_next[1] = i_act_col[1];
                win_next[2] = i_act_col[2];
            end
        endcase
    end

    always_comb begin
        o_act_pe = '0;
        for (int kr = 0; kr < 3; kr++)
            for (int kc = 0; kc < 3; kc++)
                o_act_pe[kr*3 + kc] = win_next[kc][kr];
    end

    always_ff @(posedge i_clk or posedge i_reset) begin
        if (i_reset)
            win <= '0;
        else if (i_accept && i_mode_b)
            win <= win_next;
    end

endmodule : win_shift
