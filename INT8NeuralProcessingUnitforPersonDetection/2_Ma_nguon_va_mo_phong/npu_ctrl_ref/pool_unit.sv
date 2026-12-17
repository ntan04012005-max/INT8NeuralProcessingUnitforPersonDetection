// pool_unit.sv -- average pool INT8 chay thang tren Activation SRAM (kind = 3, dong OI-6)
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Chep dung TFLite reference integer AveragePool (golden_model.avg_pool2d_int8):
//     acc = tong cua so r x s ;  count = r * s ;  nudge = count / 2
//     q   = acc > 0 ? acc + nudge : acc - nudge
//     out = clamp(q / count, act_min, act_max)        (/ cat ve 0 -> lam tron nua ra xa 0)
// Ngo vao va ngo ra cung zero-point va scale nen khong co M0 / shift.
// Cua so VALID (khong padding), buoc = stride cua descriptor. Moi lan xu ly 16
// kenh (mot tu SRAM): doc r*s tu, cong don 16 lan, roi ghi mot tu ket qua.
// Yeu cau C chia het cho 16 (VWW: 256 kenh). Khong dung mang PE cua A.

module pool_unit
    import npu_ctrl_pkg::*;
(
    input  logic                 i_clk,
    input  logic                 i_reset,
    input  logic                 i_start,
    input  desc_t                i_desc,
    output logic                 o_done,           // xung

    output logic                 o_sram_re,
    output logic [AW_ACT-1:0]    o_sram_raddr,
    input  logic [15:0][7:0]     i_sram_rdata,
    output logic                 o_sram_we,
    output logic [AW_ACT-1:0]    o_sram_waddr,
    output logic [15:0][7:0]     o_sram_wdata,
    output logic [15:0]          o_sram_wmask
);

    typedef enum logic [2:0] {S_IDLE, S_RD, S_LAST, S_WR, S_DONE} st_t;
    st_t st;

    desc_t d;
    logic [7:0]  oy, ox, h_out, w_out;
    logic [4:0]  g, n_g;                 // nhom 16 kenh
    logic [1:0]  pr, pc;                 // vi tri trong cua so
    logic        rd_d;                   // du lieu SRAM ve o chu ky nay
    logic signed [15:0] acc [0:15];      // toi da 9 * 128 = 1152

    logic [16:0] rbyte, wbyte;
    assign rbyte = d.act_in_base + ((oy * d.stride + pr) * d.w_in + (ox * d.stride + pc)) * d.c_in + g * 16;
    assign wbyte = d.act_out_base + (oy * w_out + ox) * d.c_in + g * 16;

    assign o_sram_re    = (st == S_RD);
    assign o_sram_raddr = rbyte[15:4];

    // ket qua cua 16 lan (to hop tu acc)
    logic [15:0][7:0] res;
    always_comb begin
        int cnt, q, y;
        cnt = d.r * d.s;
        for (int c = 0; c < 16; c++) begin
            q = (acc[c] > 0) ? acc[c] + cnt / 2 : acc[c] - cnt / 2;
            y = q / cnt;                                   // chia cat ve 0
            if (y < $signed(d.act_min)) y = $signed(d.act_min);
            if (y > $signed(d.act_max)) y = $signed(d.act_max);
            res[c] = y[7:0];
        end
    end

    always_ff @(posedge i_clk or posedge i_reset) begin
        if (i_reset) begin
            st <= S_IDLE; d <= '0; oy <= '0; ox <= '0; h_out <= '0; w_out <= '0;
            g <= '0; n_g <= '0; pr <= '0; pc <= '0; rd_d <= 1'b0;
            o_done <= 1'b0; o_sram_we <= 1'b0; o_sram_waddr <= '0; o_sram_wdata <= '0; o_sram_wmask <= '0;
            for (int c = 0; c < 16; c++) acc[c] <= '0;
        end else begin
            o_done <= 1'b0; o_sram_we <= 1'b0;
            rd_d   <= (st == S_RD);
            if (rd_d)                                   // cong don tu vua doc
                for (int c = 0; c < 16; c++) acc[c] <= acc[c] + $signed(i_sram_rdata[c]);
            case (st)
                S_IDLE: if (i_start) begin
                    d <= i_desc; oy <= '0; ox <= '0; g <= '0; pr <= '0; pc <= '0;
                    h_out <= f_h_out(i_desc); w_out <= f_w_out(i_desc);
                    n_g <= i_desc.c_in[8:4];
                    for (int c = 0; c < 16; c++) acc[c] <= '0;
                    st <= S_RD;
                end
                S_RD: begin                              // mot tu moi chu ky
                    if (pc == d.s - 1) begin
                        pc <= '0;
                        if (pr == d.r - 1) begin pr <= '0; st <= S_LAST; end
                        else pr <= pr + 2'd1;
                    end else pc <= pc + 2'd1;
                end
                S_LAST: st <= S_WR;                      // tu cuoi dang duoc cong don
                S_WR: begin
                    o_sram_we <= 1'b1; o_sram_waddr <= wbyte[15:4];
                    o_sram_wdata <= res; o_sram_wmask <= 16'hFFFF;
                    for (int c = 0; c < 16; c++) acc[c] <= '0;
                    if (g == n_g - 1) begin
                        g <= '0;
                        if (ox == w_out - 1) begin
                            ox <= '0;
                            if (oy == h_out - 1) st <= S_DONE;
                            else begin oy <= oy + 8'd1; st <= S_RD; end
                        end else begin ox <= ox + 8'd1; st <= S_RD; end
                    end else begin g <= g + 5'd1; st <= S_RD; end
                end
                S_DONE: begin o_done <= 1'b1; st <= S_IDLE; end
                default: st <= S_IDLE;
            endcase
        end
    end

endmodule : pool_unit
