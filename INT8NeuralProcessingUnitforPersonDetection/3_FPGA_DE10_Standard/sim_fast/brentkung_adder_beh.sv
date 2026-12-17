// BAN THU NGHIEM (chi trong thu muc nhap): bo cong hanh vi thay cho Brent-Kung
module brentkung_adder #(parameter WIDTH = 16) (
    input  logic [WIDTH-1:0] a, b, input logic cin,
    output logic [WIDTH-1:0] sum, output logic cout);
    assign {cout, sum} = a + b + cin;
endmodule
