// act_sram.sv -- Activation SRAM 64 KiB (Muc 6.3): 4096 tu x 16 byte, 1 doc + 1 ghi
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Bo cuc NHWC dong goi theo byte: phan tu (y, x, c) o byte base + (y*W + x)*C + c,
// tu = byte >> 4, vi tri trong tu = byte & 15. Doc tre 1 chu ky, ghi co mat na byte.

module act_sram
    import npu_ctrl_pkg::*;
(
    input  logic                 i_clk,
    input  logic                 i_re,
    input  logic [AW_ACT-1:0]    i_raddr,
    output logic [15:0][7:0]     o_rdata,
    input  logic                 i_we,
    input  logic [AW_ACT-1:0]    i_waddr,
    input  logic [15:0][7:0]     i_wdata,
    input  logic [15:0]          i_wmask
);

    ram_1r1w #(.BYTES(16), .DEPTH(1 << AW_ACT)) u_ram (
        .i_clk(i_clk), .i_re(i_re), .i_raddr(i_raddr), .o_rdata(o_rdata),
        .i_we(i_we), .i_waddr(i_waddr), .i_wdata(i_wdata), .i_wmask(i_wmask)
    );

endmodule : act_sram
