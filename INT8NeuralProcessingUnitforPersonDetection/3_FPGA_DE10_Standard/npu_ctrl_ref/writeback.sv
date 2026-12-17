// writeback.sv -- nhan ket qua IF-5 va ghi ve Activation SRAM (Muc 6.7)
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Ket qua den theo dung thu tu cac beat k_last: tile cot -> diem anh (hang, cot).
// IF-5 khong mang dia chi, nen writeback tu dem (ct, oy, ox):
//     dia chi byte = act_out_base + (oy * W_out + ox) * C_out + ct * 16
// Chi ghi cac kenh co ob_mask = 1. Khi C_out < 16 (8 o conv1/dw1, 2 o FC) mot
// diem anh chiem mot phan tu va co the bat dau giua tu: du lieu va mat na duoc
// DICH theo vi tri trong tu. Script dam bao act_out_base chia het cho 16 va
// C_out thuoc {2, 8} hoac la boi cua 16, nen mot vector khong bao gio vat qua
// hai tu.
// o_ob_ready = 1 suot luc chay (moi chu ky ghi duoc mot tu) -- la thanh ghi,
// khong to hop tu i_ob_valid. o_done len 1 (giu muc) khi da ghi du
// H_out * W_out * ceil(C_out / 16) vector, cho toi lan i_start ke tiep.

module writeback
    import npu_if_pkg::*, npu_ctrl_pkg::*;
(
    input  logic                     i_clk,
    input  logic                     i_reset,
    input  logic                     i_start,       // xung: bat dau mot lop
    input  desc_t                    i_desc,
    output logic                     o_done,

    // IF-5
    input  logic                     i_ob_valid,
    output logic                     o_ob_ready,
    input  logic [COLS-1:0][DW-1:0]  i_ob_data,
    input  logic [COLS-1:0]          i_ob_mask,

    // cong ghi Activation SRAM
    output logic                     o_sram_we,
    output logic [AW_ACT-1:0]        o_sram_waddr,
    output logic [15:0][7:0]         o_sram_wdata,
    output logic [15:0]              o_sram_wmask
);

    logic        run;
    logic [3:0]  ct;
    logic [7:0]  oy, ox;
    logic [7:0]  h_out, w_out;
    logic [4:0]  c_tiles;          // 1..16 tile cot (16 can 5 bit)
    logic [8:0]  c_out;
    logic [15:0] base;

    assign o_ob_ready = run;

    // dia chi byte cua vector hien tai
    logic [16:0] baddr;
    logic [3:0]  boff;
    assign baddr = base + (oy * w_out + ox) * c_out + ct * 16;
    assign boff  = baddr[3:0];

    logic last_px, last_tile;
    assign last_px   = (ox == w_out - 1) && (oy == h_out - 1);
    assign last_tile = ({1'b0, ct} == c_tiles - 5'd1);

    always_ff @(posedge i_clk or posedge i_reset) begin
        if (i_reset) begin
            run <= 1'b0; o_done <= 1'b0; ct <= '0; oy <= '0; ox <= '0;
            h_out <= '0; w_out <= '0; c_tiles <= '0; c_out <= '0; base <= '0;
            o_sram_we <= 1'b0; o_sram_waddr <= '0; o_sram_wdata <= '0; o_sram_wmask <= '0;
        end else begin
            o_sram_we <= 1'b0;
            if (i_start) begin
                run <= 1'b1; o_done <= 1'b0; ct <= '0; oy <= '0; ox <= '0;
                h_out <= f_h_out(i_desc); w_out <= f_w_out(i_desc);
                c_tiles <= f_c_tiles(i_desc); c_out <= i_desc.c_out; base <= i_desc.act_out_base;
            end else if (run && i_ob_valid) begin
                // ghi: dich du lieu va mat na theo vi tri byte trong tu
                o_sram_we    <= 1'b1;
                o_sram_waddr <= baddr[15:4];
                o_sram_wdata <= i_ob_data << (8 * boff);
                o_sram_wmask <= i_ob_mask << boff;
                // dem (ct, oy, ox)
                if (ox == w_out - 1) begin
                    ox <= '0;
                    if (oy == h_out - 1) begin
                        oy <= '0;
                        ct <= ct + 4'd1;
                    end else
                        oy <= oy + 8'd1;
                end else
                    ox <= ox + 8'd1;
                if (last_px && last_tile) begin
                    run <= 1'b0; o_done <= 1'b1;
                end
            end
        end
    end

    // synthesis translate_off
    always @(posedge i_clk)
        if (!i_reset && run && i_ob_valid && (int'(boff) + int'(c_out < 16 ? c_out : 16) > 16))
            $error("writeback: vector vat qua hai tu (act_out_base hoac C_out khong dung quy uoc)");
    // synthesis translate_on

endmodule : writeback
