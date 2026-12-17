`timescale 1ns/1ps

// Parameterizable Brent-Kung Adder 

module brentkung_adder #(
    parameter WIDTH = 16   // width
) (
    input  logic [WIDTH-1:0] a,
    input  logic [WIDTH-1:0] b,
    input  logic             cin,

    output logic [WIDTH-1:0] sum,
    output logic             cout
);

    genvar i, d;

    generate

    // Truong hop suy bien WIDTH = 1: chi la 1 full-adder don
	 
    if (WIDTH == 1) begin : gen_width1

        assign sum[0] = a[0] ^ b[0] ^ cin;
        assign cout   = (a[0] & b[0]) | (cin & (a[0] ^ b[0]));

    end else begin : gen_width_ge2

        // STAGES = ceil(log2(WIDTH)) ; NW = luy thua 2 gan nhat >= WIDTH
        localparam STAGES = $clog2(WIDTH);
        localparam NW     = 1 << STAGES;

        // Mang P/G cho toan bo chuoi tang: [0] = bit-level,
        // [1..STAGES] = up-sweep, [STAGES+1..2*STAGES-1] = down-sweep
        logic [NW-1:0] p [0:2*STAGES-1];
        logic [NW-1:0] g [0:2*STAGES-1];
        logic [WIDTH:0] c;

        // ---------------- Stage 0: Pre-processing (P/G bit-level) ----------------
        // i < WIDTH  : bit that, lay tu a,b
        // i >= WIDTH : bit "pad" ao, gan phan tu trung tinh (G=0,P=1) de
        //              khong lam sai lech bat ky phep ket hop nao
        for (i = 0; i < NW; i = i + 1) begin : gen_pg0
            if (i < WIDTH) begin : real_bit
                assign g[0][i] = a[i] & b[i];
                assign p[0][i] = a[i] ^ b[i];
            end else begin : pad_bit
                assign g[0][i] = 1'b0;
                assign p[0][i] = 1'b1;
            end
        end

        // ---------------- Up-sweep (Forward / Reduce tree): STAGES tang ----------------
        for (d = 0; d < STAGES; d = d + 1) begin : gen_up
            localparam STRIDE = 1 << (d + 1);
            for (i = 0; i < NW; i = i + 1) begin : gen_up_bit
                if ((i >= STRIDE - 1) && (((i - (STRIDE - 1)) % STRIDE) == 0)) begin : do_dot
                    dot_cell u_dot (
                        .g_hi(g[d][i]),              .p_hi(p[d][i]),
                        .g_lo(g[d][i - STRIDE/2]),   .p_lo(p[d][i - STRIDE/2]),
                        .g_out(g[d+1][i]),           .p_out(p[d+1][i])
                    );
                end else begin : do_pass
                    assign g[d+1][i] = g[d][i];
                    assign p[d+1][i] = p[d][i];
                end
            end
        end

        // ---------------- Down-sweep (Reverse / Distribute tree): STAGES-1 tang ----------------
        for (d = STAGES - 2; d >= 0; d = d - 1) begin : gen_down
            localparam STAGE_IDX = STAGES + (STAGES - 2 - d); // chi so tang doc vao
            localparam STRIDE_D  = 1 << (d + 1);
            for (i = 0; i < NW; i = i + 1) begin : gen_down_bit
                if ((i >= STRIDE_D + STRIDE_D/2 - 1) &&
                    (((i - (STRIDE_D + STRIDE_D/2 - 1)) % STRIDE_D) == 0)) begin : do_dot
                    dot_cell u_dot (
                        .g_hi(g[STAGE_IDX][i]),              .p_hi(p[STAGE_IDX][i]),
                        .g_lo(g[STAGE_IDX][i - STRIDE_D/2]), .p_lo(p[STAGE_IDX][i - STRIDE_D/2]),
                        .g_out(g[STAGE_IDX+1][i]),           .p_out(p[STAGE_IDX+1][i])
                    );
                end else begin : do_pass
                    assign g[STAGE_IDX+1][i] = g[STAGE_IDX][i];
                    assign p[STAGE_IDX+1][i] = p[STAGE_IDX][i];
                end
            end
        end

        localparam FINAL_STAGE = 2 * STAGES - 1;

        // ---------------- Final: tinh Carry roi Sum ----------------
        assign c[0] = cin;

        for (i = 0; i < WIDTH; i = i + 1) begin : gen_carry
            assign c[i+1] = g[FINAL_STAGE][i] | (p[FINAL_STAGE][i] & cin);
        end

        for (i = 0; i < WIDTH; i = i + 1) begin : gen_sum
            assign sum[i] = p[0][i] ^ c[i];
        end

        assign cout = c[WIDTH];

    end
    endgenerate

endmodule : brentkung_adder


// P/G generator (black cell)
module dot_cell (
    input  logic g_hi, p_hi,
    input  logic g_lo, p_lo,
    output logic g_out, p_out
);
    assign g_out = g_hi | (p_hi & g_lo); // G: Generate - tin hieu nho tu sinh
    assign p_out = p_hi & p_lo;          // P: Propagate - tin hieu nho lan truyen
endmodule : dot_cell