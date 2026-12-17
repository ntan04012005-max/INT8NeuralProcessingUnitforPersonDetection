// BO DEM NGO RA (FIFO) cua npu_datapath -- giu ket qua INT8 khi B chua nhan (IF-5)
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// FIFO dong bo kieu "show-ahead": phan tu dau hang luon nam san o o_data khi
// o_valid = 1, nen B doc duoc ngay trong chu ky do.
//   - ghi khi i_valid & o_ready, doc khi o_valid & i_ready, ca hai trong cung
//     mot chu ky la hop le (ke ca khi day: luc do o_ready = 0 nen khong ghi)
//   - o_valid, o_data, o_ready, o_count chi phu thuoc thanh ghi ben trong, KHONG
//     co duong to hop tu i_valid / i_ready -> an toan khi dat o ranh gioi A-B
//   - DEPTH bat ky >= 1 (khong can luy thua cua 2)
// Bo nho du lieu khong reset; khi FIFO rong o_data = 0 (khong lo gia tri cu
// hay X ra ranh gioi A-B).

module ob_fifo #(
    parameter int W     = 8,
    parameter int DEPTH = 16,
    parameter int CNT_W = $clog2(DEPTH + 1)     // suy ra, KHONG ghi de
) (
    input  logic             i_clk,
    input  logic             i_reset,           // bat dong bo, muc cao

    input  logic             i_valid,           // ghi
    output logic             o_ready,           // con cho
    input  logic [W-1:0]     i_data,

    output logic             o_valid,           // co du lieu
    input  logic             i_ready,           // doc
    output logic [W-1:0]     o_data,

    output logic [CNT_W-1:0] o_count            // so phan tu dang giu
);

    localparam int AW = (DEPTH > 1) ? $clog2(DEPTH) : 1;
    localparam logic [CNT_W-1:0] FULL = DEPTH;          // so sanh cung do rong voi o_count
    localparam logic [AW-1:0]    LAST = DEPTH - 1;      // o cuoi cua bo nho

    initial begin
        if (DEPTH < 1)
            $fatal(1, "ob_fifo: DEPTH phai >= 1");
        if (CNT_W != $clog2(DEPTH + 1))
            $fatal(1, "ob_fifo: CNT_W suy ra tu DEPTH, khong ghi de");
    end

    logic [W-1:0]  mem [0:DEPTH-1];
    logic [AW-1:0] wptr, rptr;

    logic push, pop;
    assign o_ready = (o_count != FULL);
    assign o_valid = (o_count != '0);
    assign push    = i_valid & o_ready;
    assign pop     = o_valid & i_ready;
    assign o_data  = o_valid ? mem[rptr] : '0;

    function automatic logic [AW-1:0] inc(input logic [AW-1:0] p);
        return (p == LAST) ? '0 : p + 1'b1;
    endfunction

    always_ff @(posedge i_clk) begin
        if (push)
            mem[wptr] <= i_data;
    end

    always_ff @(posedge i_clk or posedge i_reset) begin
        if (i_reset) begin
            wptr    <= '0;
            rptr    <= '0;
            o_count <= '0;
        end else begin
            if (push) wptr <= inc(wptr);
            if (pop)  rptr <= inc(rptr);
            case ({push, pop})
                2'b10:   o_count <= o_count + 1'b1;
                2'b01:   o_count <= o_count - 1'b1;
                default: ;                              // khong doi, hoac vua ghi vua doc
            endcase
        end
    end

endmodule : ob_fifo
