// BO CHON CHE DO
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Khoi to hop, khong co thanh ghi. Day la noi DUY NHAT khac nhau giua hai che do
// anh xa; mang PE va duong cong don phia sau giong het nhau o ca hai che do.
//   che do A (conv, pointwise, FC): ca 16 PE tren hang r dung CHUNG i_act_row[r]
//   che do B (depthwise)          : moi PE nhan gia tri rieng i_act_pe[r][c]

module act_dist
    import npu_if_pkg::*;
(
    input   logic                           i_mode_b,     // 0 = che do A, 1 = che do B
    input   logic [ROWS-1:0][DW-1:0]        i_act_row,    // Activation theo hang (che do A)
    input   logic [ROWS-1:0][COLS-1:0][DW-1:0] i_act_pe,  // Activation cho tung PE (che do B)
    output  logic [ROWS-1:0][COLS-1:0][DW-1:0] o_act      // Activation dua toi PE[r][c]
);

    always_comb begin
        for (int r = 0; r < ROWS; r++)
            for (int c = 0; c < COLS; c++)
                o_act[r][c] = i_mode_b ? i_act_pe[r][c] : i_act_row[r];
    end

endmodule : act_dist
