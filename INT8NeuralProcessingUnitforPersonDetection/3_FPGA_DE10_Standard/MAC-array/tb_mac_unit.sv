// tb_mac_unit.sv -- self-checking testbench for the PE (mac_unit.sv)
`timescale 1ns / 1ps

// Reference: the SystemVerilog '*' operator on signed operands, independent
// of the Booth / Brent-Kung implementation under test.
//  1. exhaustive: every (activation, weight) pair of INT8, 65536 products,
//     with random stalls
//  2. K-slot selection: random kidx every beat over all KT_DEPTH slots
//  3. gating: in_en = 0 and (ZERO_GATE) activation 0 give product 0 and
//     gated_out = 1, and the operand register keeps its old value
//     (operand isolation), checked through the hierarchy
// Expected values travel through a TB delay line that advances on the same
// accepted cycles as the DUT, so every beat is checked exactly once.
//
// ModelSim:  vlog -sv <rtl> tb_mac_unit.sv ; vsim -c tb_mac_unit -do "run -all"
//            override with -gPIPE_MUL=0 / -gZERO_GATE=0 / -gKT_DEPTH=1

module tb_mac_unit;

    parameter int KT_DEPTH  = 4;
    parameter bit PIPE_MUL  = 1'b1;
    parameter bit ZERO_GATE = 1'b1;
    parameter int STALL_PCT = 20;

    localparam int WIDTH = 8;
    localparam int KW    = (KT_DEPTH > 1) ? $clog2(KT_DEPTH) : 1;
    localparam int LAT   = 1 + PIPE_MUL;

    logic clk = 1'b0, reset = 1'b1, stall = 1'b0;
    logic w_we = 1'b0;
    logic [KW-1:0] w_addr = '0, kidx = '0;
    logic [WIDTH-1:0] w_data = '0, act_in = '0;
    logic in_en = 1'b0;
    logic [2*WIDTH-1:0] prod_out;
    logic gated_out;

    mac_unit #(.WIDTH(WIDTH), .KT_DEPTH(KT_DEPTH), .PIPE_MUL(PIPE_MUL), .ZERO_GATE(ZERO_GATE)) dut (
        .clk(clk), .reset(reset), .stall(stall),
        .w_we(w_we), .w_addr(w_addr), .w_data(w_data),
        .in_en(in_en), .act_in(act_in), .kidx(kidx),
        .prod_out(prod_out), .gated_out(gated_out)
    );

    always #5 clk = ~clk;

    // ---------------- reference state ----------------
    logic signed [WIDTH-1:0] wref [0:KT_DEPTH-1];
    logic signed [2*WIDTH-1:0] exp_prod [0:LAT-1];
    logic exp_gate [0:LAT-1];
    logic exp_live [0:LAT-1];          // 1 = a checked beat sits in this stage
    logic [WIDTH-1:0] last_act;        // value act_q must hold (operand isolation)
    int errors = 0, checks = 0, iso_checks = 0;

    function automatic logic gate_of(input logic en, input logic [WIDTH-1:0] a);
        return !en || (ZERO_GATE && a == 0);
    endfunction

    // Kept out of any ?: -- an unsigned operand there ('0) would make the
    // whole expression unsigned and zero-extend the factors.
    function automatic logic signed [2*WIDTH-1:0] mul_ref(input logic [WIDTH-1:0] a,
                                                          input logic signed [WIDTH-1:0] w);
        logic signed [2*WIDTH-1:0] r;
        r = $signed(a) * w;
        return r;
    endfunction

    // advance the reference pipeline on the same edges as the DUT
    always @(posedge clk) begin
        if (!reset && !stall) begin
            for (int i = LAT-1; i > 0; i--) begin
                exp_prod[i] <= exp_prod[i-1];
                exp_gate[i] <= exp_gate[i-1];
                exp_live[i] <= exp_live[i-1];
            end
            exp_gate[0] <= gate_of(in_en, act_in);
            if (gate_of(in_en, act_in)) exp_prod[0] <= '0;
            else                        exp_prod[0] <= mul_ref(act_in, wref[kidx]);
            exp_live[0] <= 1'b1;
            if (!gate_of(in_en, act_in)) last_act <= act_in;
        end
    end

    // compare at the falling edge, when every register is stable
    always @(negedge clk) begin
        if (!reset) begin
            if (exp_live[LAT-1]) begin
                checks++;
                if (prod_out !== exp_prod[LAT-1] || gated_out !== exp_gate[LAT-1]) begin
                    errors++;
                    if (errors <= 10)
                        $display("FAIL t=%0t prod_out=%0d gated=%0b  expected %0d gated=%0b",
                                 $time, $signed(prod_out), gated_out, exp_prod[LAT-1], exp_gate[LAT-1]);
                end
            end
            iso_checks++;
            if (dut.act_q !== last_act) begin
                errors++;
                if (errors <= 10)
                    $display("FAIL t=%0t operand isolation: act_q=%0d, expected %0d (last non-gated activation)",
                             $time, $signed(dut.act_q), $signed(last_act));
            end
        end
    end

    // ---------------- stimulus helpers (drive on the falling edge) ----------------
    task automatic write_w(input int slot, input logic signed [WIDTH-1:0] v);
        @(negedge clk);
        in_en = 1'b0; stall = 1'b0;
        w_we = 1'b1; w_addr = slot; w_data = v;
        @(negedge clk);
        w_we = 1'b0;
        wref[slot] = v;                 // reference RF updated after the DUT edge
    endtask

    // present one beat until it is accepted (a cycle with stall = 0)
    task automatic beat(input logic en, input logic [WIDTH-1:0] a, input int slot);
        do begin
            @(negedge clk);
            in_en = en; act_in = a; kidx = slot;
            stall = ($urandom_range(99) < STALL_PCT);
        end while (stall);
    endtask

    task automatic drain;
        repeat (LAT + 2) begin
            @(negedge clk);
            in_en = 1'b0; stall = 1'b0;
        end
    endtask

    initial begin
        for (int i = 0; i < LAT; i++) begin exp_prod[i] = '0; exp_gate[i] = 1'b1; exp_live[i] = 1'b0; end
        for (int i = 0; i < KT_DEPTH; i++) wref[i] = '0;
        last_act = '0;
        repeat (3) @(negedge clk);
        for (int i = 0; i < KT_DEPTH; i++) write_w(i, 0);
        reset = 1'b0;

        // 1. exhaustive INT8 x INT8, the weight rotates through the K-slots
        for (int w = -128; w < 128; w++) begin
            drain;
            write_w((w + 128) % KT_DEPTH, w);
            for (int a = -128; a < 128; a++)
                beat(1'b1, a, (w + 128) % KT_DEPTH);
        end
        drain;
        $display("exhaustive 256 x 256 products done (%0d checks, %0d errors so far)", checks, errors);

        // 2. random K-slot per beat
        for (int i = 0; i < KT_DEPTH; i++) write_w(i, $urandom_range(255));
        for (int n = 0; n < 5000; n++)
            beat(1'b1, $urandom_range(255), $urandom_range(KT_DEPTH-1));
        drain;

        // 3. gating: disabled beats and zero activations mixed with normal ones
        for (int n = 0; n < 5000; n++) begin
            case ($urandom_range(3))
                0: beat(1'b0, $urandom_range(255), $urandom_range(KT_DEPTH-1));   // not enabled
                1: beat(1'b1, 8'd0, $urandom_range(KT_DEPTH-1));                  // raw activation 0
                default: beat(1'b1, $urandom_range(255), $urandom_range(KT_DEPTH-1));
            endcase
        end
        drain;

        $display("tb_mac_unit KT_DEPTH=%0d PIPE_MUL=%0d ZERO_GATE=%0d: %0d product checks, %0d isolation checks",
                 KT_DEPTH, PIPE_MUL, ZERO_GATE, checks, iso_checks);
        if (errors == 0) $display("ALL TESTS PASSED");
        else             $display("%0d ERROR(S)", errors);
        $finish;
    end

endmodule
