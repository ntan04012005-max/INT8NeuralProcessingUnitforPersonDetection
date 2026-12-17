// ram_1r1w.sv -- SRAM mot cong doc, mot cong ghi, doc dong bo tre 1 chu ky, ghi co mat na byte
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Khoi chung cho Activation / Weight / Param / Descriptor SRAM va line buffer.
// Byte j cua tu nam o bit [8*j +: 8]. Doc va ghi cung dia chi trong mot chu ky
// tra ve du lieu CU (read-first) -- hop dong cua B la khong doc vung dang ghi.

module ram_1r1w #(
    parameter int BYTES = 16,
    parameter int DEPTH = 4096,
    parameter int AW    = (DEPTH > 1) ? $clog2(DEPTH) : 1     // suy ra, KHONG ghi de
) (
    input  logic                 i_clk,
    input  logic                 i_re,
    input  logic [AW-1:0]        i_raddr,
    output logic [BYTES*8-1:0]   o_rdata,     // tre 1 chu ky
    input  logic                 i_we,
    input  logic [AW-1:0]        i_waddr,
    input  logic [BYTES*8-1:0]   i_wdata,
    input  logic [BYTES-1:0]     i_wmask
);

    logic [BYTES*8-1:0] mem [0:DEPTH-1];

    always_ff @(posedge i_clk) begin
        if (i_re)
            o_rdata <= mem[i_raddr];
        if (i_we)
            for (int j = 0; j < BYTES; j++)
                if (i_wmask[j])
                    mem[i_waddr][8*j +: 8] <= i_wdata[8*j +: 8];
    end

endmodule : ram_1r1w
