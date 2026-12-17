// mac_unit.sv -- Processing Element (PE) of the Fig.1 PE array, U01 INT8 NPU
`timescale 1ns / 1ps

// Follows Fig.1 and Bang IV of "De xuat kien truc NPU INT8 ... CCTV":
//  - Weight-stationary, modified-Booth multiplier + Brent-Kung adders reused
//    from the previous PE (Partial_Products / Partial_Products_Adder).
//  - INT8 only: the INT4 sub-mode is removed (Bang IV).
//  - NO accumulator inside the PE. Fig.1 accumulates "theo cot": every
//    column adds the products of its ROWS PEs in the same cycle, and the
//    16 x INT32 psum row adds (reference RTL: pe_array_reference/) the
//    consecutive K-tiles. The 32-bit accumulator of Bang IV IS that psum
//    row; a per-PE accumulator would never be used by either mapping mode.
//  - Data gating (Bang IV "gating khi activation = 0"): a beat that is not
//    enabled or whose raw activation code is 0 does not load the operand
//    registers, so the multiplier inputs do not toggle, and the product is
//    forced to 0. The value is unchanged (0 * w = 0); only switching drops.
//    Note: the PE multiplies RAW int8 codes (in_zp is folded into the bias,
//    golden model A2). With in_zp = -128 a ReLU zero is the code -128, so
//    this gate fires only on the code 0 (golden model A8).
//  - Weight register file of KT_DEPTH K-slots, selected per beat by kidx.
//    Fig.1 keeps ONE psum row "xuyen nhieu K-tile", so the K-tiles of one
//    output pixel pass back to back and each needs different weights; with
//    a single weight register the array would stop to reload between them.
//    KT_DEPTH = 16 covers Kmax = 256 of the VWW model at 16 rows.
//    KT_DEPTH = 1 is exactly the "one fixed weight" PE of section 4.2.
//
// Pipeline (all stages hold while stall = 1):
//   S1  act_q / kidx_q / gate_q  <- inputs          (operand isolation)
//   S2  prod_q <- gate_q ? 0 : act_q * wrf[kidx_q]  (only if PIPE_MUL)
// Latency input -> prod_out: 1 + PIPE_MUL accepted cycles.
//
// The weight write port is not stalled. The controller must not overwrite
// a K-slot while beats that read it are still in S1/S2 (drain first).
//
// Multiplier bypass (OI-3, only if BYPASS = 1; BYPASS = 0 is bit-for-bit the
// PE above, so the existing testbenches still apply):
//   - act_in == in_zp == -128 : the product in_zp * w = -128 * w is computed as
//     (-w) <<< 7 -- a negate and a shift, no multiplier
//   - w == 0                   : the product is 0
// Both give EXACTLY the value the multiplier would give (no arithmetic change,
// no bias change). The weight of the beat is read at S1 with the input kidx
// (the same slot S2 would read, since weights do not change in flight), the
// cheap value goes to its own register byp_q, and act_q / kidx_q are NOT
// loaded: both Booth operands keep still, so the multiplier does not toggle.
// gated_out keeps its meaning (enabled PE or not, used for utilization);
// byp_out = 1 marks a beat that took the cheap path.

module mac_unit #(
    parameter int WIDTH     = 8,     // INT8 datapath only
    parameter int KT_DEPTH  = 16,    // K-slots in the weight register file
    parameter bit PIPE_MUL  = 1'b1,  // register the product before the column adder
    parameter bit ZERO_GATE = 1'b1,  // data gating on raw activation code 0
    parameter bit BYPASS    = 1'b0,  // OI-3 multiplier bypass (act == in_zp == -128, or w == 0)
    parameter int KW        = (KT_DEPTH > 1) ? $clog2(KT_DEPTH) : 1  // derived, do not override
) (
    input  logic                    clk,
    input  logic                    reset,      // async, active-high (as the Booth sub-modules)
    input  logic                    stall,      // freeze S1/S2 (backpressure)

    // weight register file write port
    input  logic                    w_we,
    input  logic [KW-1:0]           w_addr,
    input  logic [WIDTH-1:0]        w_data,

    // one beat of the activation stream
    input  logic                    in_en,      // beat valid AND this PE's row and column enabled
    input  logic [WIDTH-1:0]        act_in,
    input  logic [KW-1:0]           kidx,       // K-slot of the weight to use
    input  logic [WIDTH-1:0]        in_zp,      // input zero-point of the layer (used only if BYPASS)

    // to the column adder tree
    output logic [2*WIDTH-1:0]      prod_out,   // signed product, 0 when gated
    output logic                    gated_out,  // 1 = no multiplication this beat
    output logic                    byp_out     // 1 = product taken from the cheap path (BYPASS)
);

    initial begin
        if (WIDTH != 8)
            $fatal(1, "mac_unit: the U01 PE is INT8 only (WIDTH must be 8)");
        if (KT_DEPTH < 1)
            $fatal(1, "mac_unit: KT_DEPTH must be >= 1");
        if (KW != ((KT_DEPTH > 1) ? $clog2(KT_DEPTH) : 1))
            $fatal(1, "mac_unit: KW is derived from KT_DEPTH, do not override it");
    end

    localparam int PW = 2*WIDTH;

    // ---------------- weight register file (weight-stationary) ----------------
    // [BAN KIT] dat trong MLAB (doc to hop duoc), khong ton M10K; B chi nap khi mac_idle = 1 nen khong
    // bao gio doc/ghi cung luc -> bo logic kiem tra doc-trong-khi-ghi (no_rw_check)
    (* ramstyle = "MLAB, no_rw_check" *) logic [WIDTH-1:0] wrf [0:KT_DEPTH-1];

    always_ff @(posedge clk) begin
        if (w_we)
            wrf[w_addr] <= w_data;
    end

    // ---------------- S1: operand registers with data gating ----------------
    logic gate;
    assign gate = ~in_en | (ZERO_GATE & (act_in == '0));

    // multiplier bypass (constant 0 when BYPASS = 0, removed by synthesis)
    localparam logic [WIDTH-1:0] ZP_M128 = {1'b1, {(WIDTH-1){1'b0}}};   // -128
    logic [WIDTH-1:0]     w_in;       // weight of THIS beat, read at S1
    logic signed [PW-1:0] w_ext, byp_val;
    logic                 zp_hit, wz_hit, cheap;

    assign w_in    = wrf[kidx];
    assign w_ext   = $signed({{WIDTH{w_in[WIDTH-1]}}, w_in});
    assign zp_hit  = BYPASS && (in_zp == ZP_M128) && (act_in == in_zp);
    assign wz_hit  = BYPASS && (w_in == '0);
    assign cheap   = !gate && (zp_hit || wz_hit);
    assign byp_val = zp_hit ? -(w_ext <<< (WIDTH-1)) : '0;        // -128 * w, or 0 when w == 0

    logic [WIDTH-1:0]     act_q;
    logic [KW-1:0]        kidx_q;
    logic                 gate_q, cheap_q;
    logic signed [PW-1:0] byp_q;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            act_q   <= '0;
            kidx_q  <= '0;
            gate_q  <= 1'b1;
            cheap_q <= 1'b0;
            byp_q   <= '0;
        end else if (!stall) begin
            gate_q  <= gate;
            cheap_q <= cheap;
            if (!gate && !cheap) begin  // gated or bypassed beat: Booth operands keep their old value
                act_q  <= act_in;
                kidx_q <= kidx;
            end
            if (cheap)
                byp_q <= byp_val;
        end
    end

    // ---------------- modified-Booth multiply (reused sub-modules) ----------------
    // act_q is the value operand, the stationary weight is the Booth-encoded
    // operand, as in the previous PE.
    logic [WIDTH-1:0]               w_sel;
    logic [(WIDTH/2)*(WIDTH+1)-1:0] pp_flat;
    logic [WIDTH/2-1:0]             pp_sign;
    logic [PW-1:0]                  product;

    assign w_sel = wrf[kidx_q];

    Partial_Products #(.WIDTH(WIDTH)) u_pp (
        .A_ff    (act_q),
        .B_ff    (w_sel),
        .PP_flat (pp_flat),
        .sign    (pp_sign)
    );

    Partial_Products_Adder #(.WIDTH(WIDTH)) u_ppa (
        .PP_flat (pp_flat),
        .sign    (pp_sign),
        .out     (product)
    );

    // ---------------- S2: product register (optional) ----------------
    generate
        if (PIPE_MUL) begin : gen_pipe
            logic [PW-1:0] prod_q;
            logic          gated_q, byp_flag_q;
            always_ff @(posedge clk or posedge reset) begin
                if (reset) begin
                    prod_q     <= '0;
                    gated_q    <= 1'b1;
                    byp_flag_q <= 1'b0;
                end else if (!stall) begin
                    prod_q     <= gate_q ? '0 : (cheap_q ? byp_q : product);
                    gated_q    <= gate_q;
                    byp_flag_q <= cheap_q;
                end
            end
            assign prod_out  = prod_q;
            assign gated_out = gated_q;
            assign byp_out   = byp_flag_q;
        end else begin : gen_nopipe
            assign prod_out  = gate_q ? '0 : (cheap_q ? byp_q : product);
            assign gated_out = gate_q;
            assign byp_out   = cheap_q;
        end
    endgenerate

endmodule : mac_unit
