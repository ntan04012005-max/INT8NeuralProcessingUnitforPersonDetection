// ram_1r1w.sv -- SRAM mot cong doc, mot cong ghi, doc dong bo tre 1 chu ky, ghi co mat na byte
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Khoi chung cho Activation / Weight / Param / Descriptor SRAM va line buffer.
// Byte j cua tu nam o bit [8*j +: 8]. Doc va ghi cung dia chi trong mot chu ky
// tra ve du lieu CU (read-first) -- hop dong cua B la khong doc vung dang ghi.
//
// [BAN KIT DE10-Standard]
//   NPU_FPGA dinh nghia (Quartus, trong .qsf): goi thang khoi nho altsyncram cua Intel -> chac chan nam
//     trong M10K. Cung hanh vi ban mo phong: doc tre 1 chu ky, giu du lieu khi i_re = 0, ghi theo mat na
//     byte, doc/ghi cung dia chi tra du lieu CU (OLD_DATA).
//   Khong dinh nghia (ModelSim): giu nguyen mo hinh hanh vi cua ban mo phong.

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

`ifdef NPU_FPGA
    altsyncram #(
        .operation_mode                     ("DUAL_PORT"),
        .intended_device_family             ("Cyclone V"),
        .lpm_type                           ("altsyncram"),
        .ram_block_type                     ("M10K"),
        .width_a                            (BYTES * 8),
        .widthad_a                          (AW),
        .numwords_a                         (DEPTH),
        .width_b                            (BYTES * 8),
        .widthad_b                          (AW),
        .numwords_b                         (DEPTH),
        .width_byteena_a                    (BYTES),
        .byte_size                          (8),
        .address_reg_b                      ("CLOCK0"),
        .rdcontrol_reg_b                    ("CLOCK0"),
        .outdata_reg_b                      ("UNREGISTERED"),
        .outdata_aclr_b                     ("NONE"),
        .read_during_write_mode_mixed_ports ("OLD_DATA"),
        .power_up_uninitialized             ("FALSE")
    ) u_m10k (
        .clock0         (i_clk),
        .wren_a         (i_we),
        .address_a      (i_waddr),
        .data_a         (i_wdata),
        .byteena_a      (i_wmask),
        .rden_b         (i_re),
        .address_b      (i_raddr),
        .q_b            (o_rdata),
        // khong dung
        .aclr0 (1'b0), .aclr1 (1'b0), .addressstall_a (1'b0), .addressstall_b (1'b0),
        .byteena_b (1'b1), .clock1 (1'b1), .clocken0 (1'b1), .clocken1 (1'b1), .clocken2 (1'b1),
        .clocken3 (1'b1), .data_b ({(BYTES * 8){1'b1}}), .eccstatus (), .q_a (), .rden_a (1'b1),
        .wren_b (1'b0)
    );
`else
    logic [BYTES*8-1:0] mem [0:DEPTH-1];

    always_ff @(posedge i_clk) begin
        if (i_re)
            o_rdata <= mem[i_raddr];
        if (i_we)
            for (int j = 0; j < BYTES; j++)
                if (i_wmask[j])
                    mem[i_waddr][8*j +: 8] <= i_wdata[8*j +: 8];
    end
`endif

endmodule : ram_1r1w
