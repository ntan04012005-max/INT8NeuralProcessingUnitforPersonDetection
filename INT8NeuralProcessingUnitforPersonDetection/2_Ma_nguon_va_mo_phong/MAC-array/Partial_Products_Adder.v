// PARTIAL PRODUCTS ADDER
`timescale 1ns / 1ps

// WIDTH must be even. Sums NUM_PP = WIDTH/2 modified-Booth partial
// products (each PPi is a WIDTH+1 bit signed value, one's-complement
// coded with a +1 correction indicated by sign[i]) into a 2*WIDTH
// signed product.
module Partial_Products_Adder #(
    parameter WIDTH = 8
) (
    input  [(WIDTH/2)*(WIDTH+1)-1:0] PP_flat,
    input  [WIDTH/2-1:0]             sign,
    output [2*WIDTH-1:0]             out);

    localparam NUM_PP     = WIDTH/2;
    localparam OUT_WIDTH  = 2*WIDTH;

    // Per-row: sign-extend PPi to OUT_WIDTH, add its own +1 correction
    // (sign[i]), then shift left by 2*i.
    wire [OUT_WIDTH-1:0] row [0:NUM_PP-1];

    genvar i;
    generate
        for (i = 0; i < NUM_PP; i = i + 1) begin : gen_row
            wire [WIDTH:0]      pp_i      = PP_flat[(i+1)*(WIDTH+1)-1 -: (WIDTH+1)];
            wire                pp_sign   = pp_i[WIDTH];
            wire [OUT_WIDTH-1:0] pp_ext   = { {(OUT_WIDTH-WIDTH-1){pp_sign}}, pp_i };
            wire [OUT_WIDTH-1:0] corr     = { {(OUT_WIDTH-1){1'b0}}, sign[i] };
            wire [OUT_WIDTH-1:0] term;
            wire                 term_cout;

            brentkung_adder #(.WIDTH(OUT_WIDTH)) u_corr_add (
                .a    (pp_ext),
                .b    (corr),
                .cin  (1'b0),
                .sum  (term),
                .cout (term_cout)
            );

            assign row[i] = term << (2*i);
        end
    endgenerate

    // Accumulate all rows.
    wire [OUT_WIDTH-1:0] acc [0:NUM_PP-1];
    assign acc[0] = row[0];

    genvar k;
    generate
        for (k = 1; k < NUM_PP; k = k + 1) begin : gen_sum
            wire acc_cout_unused;
            brentkung_adder #(.WIDTH(OUT_WIDTH)) u_add (
                .a    (acc[k-1]),
                .b    (row[k]),
                .cin  (1'b0),
                .sum  (acc[k]),
                .cout (acc_cout_unused)
            );
        end
    endgenerate

    assign out = acc[NUM_PP-1];

endmodule
