// line_buffer.sv -- 3 bank x 768 byte giu 3 dong anh cho lop depthwise (Muc 6.4)
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Moi bank 48 tu x 16 byte = mot dong anh vao (W*C toi da 768 byte o VWW).
// Ghi: mot tu vao mot bank moi chu ky. Doc: CA BA bank cung dia chi, 48 byte,
// tre 1 chu ky. addr_gen giu anh xa bank -> dong.

module line_buffer
    import npu_ctrl_pkg::*;
(
    input  logic                     i_clk,
    input  logic                     i_we,
    input  logic [1:0]               i_wbank,
    input  logic [LB_AW-1:0]         i_waddr,
    input  logic [15:0][7:0]         i_wdata,
    input  logic                     i_re,
    input  logic [LB_AW-1:0]         i_raddr,
    output logic [2:0][15:0][7:0]    o_rdata
);

    genvar b;
    generate
        for (b = 0; b < 3; b = b + 1) begin : gen_bank
            ram_1r1w #(.BYTES(16), .DEPTH(48)) u_bank (
                .i_clk(i_clk), .i_re(i_re), .i_raddr(i_raddr), .o_rdata(o_rdata[b]),
                .i_we(i_we && (i_wbank == b)), .i_waddr(i_waddr), .i_wdata(i_wdata),
                .i_wmask(16'hFFFF)
            );
        end
    endgenerate

endmodule : line_buffer
