// EPILOGUE: requantization 16 lan, psum INT32 -> ma INT8 cua lop sau
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Moi lan c xu ly mot kenh ra, voi bo tham so rieng (bias, M0, n) nap qua IF-4.
// Bon buoc, khop TUNG BIT voi requantize() / multiply_by_quantized_multiplier()
// trong golden_model.py (gemmlowp, lam tron "double"):
//   1. v  = acc + bias                                   (32 bit co dau)
//   2. SRDHM(v, M0): p = v * M0 (64 bit); q = p + (p >= 0 ? 2^30 : 1 - 2^30)
//                    hi = q / 2^31, CHIA LAM TRON VE 0 (khong phai dich so hoc)
//   3. RDBPOT(hi, n): mask = 2^n - 1; thr = (mask >> 1) + (hi < 0)
//                    r = (hi >>> n) + ((hi & mask) > thr)
//   4. out = clamp(r + out_zp, act_min, act_max)          -> INT8
// KHONG duoc dung cong thuc gon (x*M0 + 2^(30+n)) >> (31+n): lech +-1 LSB.
//
// Pipeline 3 tang, thong luong 1 vector / chu ky (che do B moi beat deu k_last):
//   S1  v  = acc + bias
//   S2  p  = v * M0                    (16 bo nhan 32 x 33 bit)
//   S3  phan con lai cua buoc 2, buoc 3, buoc 4 -> o_data
// Bat tay valid/ready, ca pipeline cung dung khi o_valid = 1 ma i_ready = 0.
// o_ready la to hop tu i_ready (mot cong OR) -- day la ben TRONG khoi A; ranh
// gioi IF-5 do npu_datapath + ob_fifo dam bao chi lay ra tu thanh ghi.
//
// Gia dinh theo hop dong (IF-1, IF-4): tham so lan va cau hinh lop (out_zp,
// act_min, act_max) chi doi khi o_mac_idle = 1, nen moi tang doc thang tu
// thanh ghi ma khong can mang theo. M0 trong [0, 2^31), n trong [0, 31].
// Lan co i_mask = 0 van tinh nhung ket qua bo qua (tham so co the la rac).

module epilogue
    import npu_if_pkg::*;
(
    input  logic                          i_clk,
    input  logic                          i_reset,      // bat dong bo, muc cao

    // tu mac_core: mot vector psum hoan chinh (beat k_last)
    input  logic                          i_valid,
    output logic                          o_ready,
    input  logic [COLS-1:0][PSUM_W-1:0]   i_acc,        // psum 16 kenh, co dau
    input  logic [COLS-1:0]               i_mask,       // kenh hop le

    // IF-4: nap tham so cho mot lan moi chu ky
    input  logic                          i_pl_we,
    input  logic [$clog2(COLS)-1:0]       i_pl_lane,
    input  logic [PSUM_W-1:0]             i_pl_bias,    // bias da gop zero-point, co dau
    input  logic [M0_W-1:0]               i_pl_m0,      // M0 trong [0, 2^31)
    input  logic [SH_W-1:0]               i_pl_shift,   // so bit dich phai n

    // cau hinh lop (chot o npu_datapath tu IF-1)
    input  logic [DW-1:0]                 i_out_zp,
    input  logic [DW-1:0]                 i_act_min,
    input  logic [DW-1:0]                 i_act_max,

    // ra bo dem ngo ra
    output logic                          o_valid,
    input  logic                          i_ready,
    output logic [COLS-1:0][DW-1:0]       o_data,       // ket qua INT8
    output logic [COLS-1:0]               o_mask
);

    // ---------------- tep tham so tung lan ----------------
    logic signed [PSUM_W-1:0] bias_rf [0:COLS-1];
    logic        [M0_W-1:0]   m0_rf   [0:COLS-1];
    logic        [SH_W-1:0]   n_rf    [0:COLS-1];

    always_ff @(posedge i_clk or posedge i_reset) begin
        if (i_reset) begin
            for (int c = 0; c < COLS; c++) begin
                bias_rf[c] <= '0;
                m0_rf[c]   <= '0;
                n_rf[c]    <= '0;
            end
        end else if (i_pl_we) begin
            bias_rf[i_pl_lane] <= i_pl_bias;
            m0_rf[i_pl_lane]   <= i_pl_m0;
            n_rf[i_pl_lane]    <= i_pl_shift;
        end
    end

    // ---------------- phan cuoi cua buoc 2 + buoc 3 + buoc 4 ----------------
    // Moi bien deu khai bao signed 64 bit de khong toan hang khong dau nao lot
    // vao bieu thuc (lot vao la ca bieu thuc thanh khong dau, >>> thanh dich logic).
    function automatic logic [DW-1:0] requant_tail(
        input logic signed [63:0]   p,        // v * M0
        input logic        [SH_W-1:0] n,
        input logic        [DW-1:0] out_zp,
        input logic        [DW-1:0] act_min,
        input logic        [DW-1:0] act_max
    );
        logic signed [63:0] q, hi, mask, rem, thr, r, y, zp, lo, up;
        // buoc 2 (tiep): cong nudge roi chia 2^31 lam tron ve 0
        q  = p + (p[63] ? (64'sd1 - (64'sd1 <<< 30)) : (64'sd1 <<< 30));
        hi = q[63] ? -((-q) >>> 31) : (q >>> 31);
        // buoc 3: RoundingDivideByPOT
        mask = (64'sd1 <<< n) - 64'sd1;
        rem  = hi & mask;
        thr  = (mask >>> 1) + (hi[63] ? 64'sd1 : 64'sd0);
        r    = (hi >>> n) + ((rem > thr) ? 64'sd1 : 64'sd0);
        // buoc 4: zero-point va kep (gan signed 8 -> signed 64 la mo rong dau)
        zp = $signed(out_zp);
        lo = $signed(act_min);
        up = $signed(act_max);
        y  = r + zp;
        if (y < lo)      return act_min;
        else if (y > up) return act_max;
        else             return y[DW-1:0];
    endfunction

    // ---------------- pipeline 3 tang ----------------
    logic [2:0] vld;                      // vld[i] = tang S(i+1) dang giu vector hop le
    logic       adv;                      // ca pipeline tien len chu ky nay

    assign adv     = !vld[2] || i_ready;
    assign o_ready = adv;
    assign o_valid = vld[2];

    logic signed [PSUM_W-1:0] s1_v [0:COLS-1];   // S1: acc + bias
    logic signed [63:0]       s2_p [0:COLS-1];   // S2: v * M0
    logic [COLS-1:0]          s1_mask, s2_mask;

    always_ff @(posedge i_clk or posedge i_reset) begin
        if (i_reset) begin
            vld     <= '0;
            s1_mask <= '0;
            s2_mask <= '0;
            o_mask  <= '0;
            o_data  <= '0;
            for (int c = 0; c < COLS; c++) begin
                s1_v[c] <= '0;
                s2_p[c] <= '0;
            end
        end else if (adv) begin
            vld     <= {vld[1], vld[0], i_valid};
            s1_mask <= i_mask;
            s2_mask <= s1_mask;
            o_mask  <= s2_mask;
            for (int c = 0; c < COLS; c++) begin
                // S1: hai toan hang 32 bit co dau
                s1_v[c]   <= $signed(i_acc[c]) + bias_rf[c];
                // S2: ve trai 64 bit nen hai toan hang duoc mo rong dau len 64 truoc khi
                //     nhan; M0 them bit 0 o dau de chac chan duong
                s2_p[c]   <= s1_v[c] * $signed({1'b0, m0_rf[c]});
                // S3
                o_data[c] <= requant_tail(s2_p[c], n_rf[c], i_out_zp, i_act_min, i_act_max);
            end
        end
    end

endmodule : epilogue
