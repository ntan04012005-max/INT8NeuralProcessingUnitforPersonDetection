// CAY CONG THEO COT
// By: Huynh Trung Kien (hoan thien tu pe_array_reference/col_adder_tree.sv)
`timescale 1ns / 1ps

// Cong N tich co dau cua mot cot PE trong CUNG mot chu ky, bang cay can bang
// cac bo cong Brent-Kung (dung lai brentkung_adder.sv). Khoi to hop; thanh ghi
// nam o pe_array.sv.
//
// Do rong: N tich INT8 can IN_W + clog2(N) bit. Voi N = 16, truong hop xau nhat
// la 16 * (-128)^2 = 2^18, can 20 bit co dau -> OUT_W mac dinh khong the tran
// (golden model co test "column adder width" kiem tra dieu nay).

module col_adder_tree #(
    parameter int N     = 16,
    parameter int IN_W  = 16,
    parameter int OUT_W = IN_W + ((N > 1) ? $clog2(N) : 0)
) (
    input  logic [N-1:0][IN_W-1:0] i_in,    // N tich co dau
    output logic [OUT_W-1:0]       o_sum    // tong co dau
);

    initial begin
        if (OUT_W < IN_W + ((N > 1) ? $clog2(N) : 0))
            $fatal(1, "col_adder_tree: OUT_W qua nho, tong cot co the tran");
    end

    localparam int L  = (N > 1) ? $clog2(N) : 0;   // so tang cua cay
    localparam int NP = 1 << L;                    // N lam tron len luy thua 2

    // lvl[l][i]: nut i o tang l (tang 0 = cac tich da mo rong dau)
    logic [OUT_W-1:0] lvl [0:L][0:NP-1];

    genvar l, i;
    generate
        for (i = 0; i < NP; i = i + 1) begin : gen_leaf
            if (i < N) begin : real_in
                assign lvl[0][i] = {{(OUT_W-IN_W){i_in[i][IN_W-1]}}, i_in[i]};
            end else begin : pad_in
                assign lvl[0][i] = '0;
            end
        end

        for (l = 0; l < L; l = l + 1) begin : gen_level
            for (i = 0; i < (NP >> (l+1)); i = i + 1) begin : gen_node
                logic cout_unused;
                brentkung_adder #(.WIDTH(OUT_W)) u_add (
                    .a    (lvl[l][2*i]),
                    .b    (lvl[l][2*i+1]),
                    .cin  (1'b0),
                    .sum  (lvl[l+1][i]),
                    .cout (cout_unused)
                );
            end
        end
    endgenerate

    assign o_sum = lvl[L][0];

endmodule : col_adder_tree
