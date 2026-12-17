// PARTIAL PRODUCTS GENERATOR
`timescale 1ns / 1ps

// WIDTH must be even (modified Booth radix-4 groups pairs of bits).
// NUM_PP = WIDTH/2 partial products, each (WIDTH+1) bits wide, packed
// into PP_flat (PP_flat[(i+1)*(WIDTH+1)-1 -: (WIDTH+1)] is PPi).
module Partial_Products #(
    parameter WIDTH = 8
) (
    input  [WIDTH-1:0]                A_ff,
    input  [WIDTH-1:0]                B_ff,
    output [(WIDTH/2)*(WIDTH+1)-1:0]  PP_flat,
    output [WIDTH/2-1:0]              sign);

    localparam NUM_PP = WIDTH/2;

    wire [WIDTH:0] multiplicand;
    assign multiplicand = { B_ff , 1'b0};

    genvar i;
    generate
        for (i = 0; i < NUM_PP; i = i + 1) begin : gen_pp
            Booth_Encoder #(.WIDTH(WIDTH)) Boothencode (
                .multiplicand (multiplicand[2*i+2 -: 3]),
                .A_ff         (A_ff),
                .PP           (PP_flat[(i+1)*(WIDTH+1)-1 -: (WIDTH+1)]),
                .sign         (sign[i])
            );
        end
    endgenerate

endmodule
