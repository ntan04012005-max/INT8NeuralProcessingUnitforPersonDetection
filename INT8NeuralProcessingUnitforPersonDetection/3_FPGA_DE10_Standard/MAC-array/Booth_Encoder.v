// BOOTH ENCODER
`timescale 1ns / 1ps


module Booth_Encoder #(
    parameter WIDTH = 8
) (
    input      [2:0]       multiplicand,
    input      [WIDTH-1:0] A_ff,
    output     [WIDTH:0]   PP,
    output reg              sign);

    reg [WIDTH:0] PP_temp;
    always@(*) begin
        case(multiplicand)
            3'b000: begin PP_temp = {(WIDTH+1){1'b0}};        sign = 0; end
            3'b001: begin PP_temp = {A_ff[WIDTH-1] , A_ff};    sign = 0; end
            3'b010: begin PP_temp = {A_ff[WIDTH-1] , A_ff};    sign = 0; end
            3'b011: begin PP_temp = {A_ff , 1'b0};             sign = 0; end
            3'b100: begin PP_temp = {~A_ff, 1'b1};             sign = 1; end
            3'b101: begin PP_temp = {~A_ff[WIDTH-1] , ~A_ff};  sign = 1; end
            3'b110: begin PP_temp = {~A_ff[WIDTH-1] , ~A_ff};  sign = 1; end
            3'b111: begin PP_temp = {(WIDTH+1){1'b0}};        sign = 0; end
        endcase
    end

    assign PP = PP_temp;
endmodule
