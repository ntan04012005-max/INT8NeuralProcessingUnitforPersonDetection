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
//
// [BAN KIT DE10-Standard] rut gon tai nguyen, cung ket qua tung bit:
//   * Khong con 16 bo chia: |q| <= 1156 va count = 1..9 nen q / count (cat ve 0) bang DUNG
//     (|q| * m) >> 16 voi m = ceil(65536 / count) (da kiem het moi gia tri). Mot bo nhan dung
//     chung, tinh lan luot 16 kenh trong trang thai S_DIV (16 chu ky moi tu ket qua).
//   * Dia chi doc / ghi tinh bang cong don thay vi nhan moi chu ky. Ghi ra lien tiep: +16 byte.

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

    typedef enum logic [2:0] {S_IDLE, S_RD, S_LAST, S_DIV, S_WR, S_DONE} st_t;
    st_t st;

    logic [1:0]  r_k, s_k;               // kich thuoc cua so
    logic [7:0]  oy, ox, h_out, w_out;
    logic [4:0]  g, n_g;                 // nhom 16 kenh
    logic [1:0]  pr, pc;                 // vi tri trong cua so
    logic [3:0]  lane;                   // kenh dang chia (S_DIV)
    logic        rd_d;                   // du lieu SRAM ve o chu ky nay
    logic signed [15:0] acc [0:15];      // toi da 9 * 128 = 1152
    logic [15:0][7:0]   res_q;
    logic signed [7:0]  amin, amax;
    logic [2:0]  half;                   // count / 2
    logic [16:0] mrec;                   // ceil(65536 / count)

    // ---- dia chi byte (17 bit, SRAM 64 KiB) ----
    logic [16:0] cin_b, row_b, sx_b, sy_b;           // buoc: 1 diem anh, 1 hang, stride ngang, stride doc
    logic [16:0] rowbase, pix0, grp, rd_row, rd_addr, wr_addr;

    assign o_sram_re    = (st == S_RD);
    assign o_sram_raddr = rd_addr[15:4];

    // ---- hang so tu descriptor luc i_start ----
    function automatic logic [16:0] mul_small(input logic [1:0] k, input logic [16:0] x);
        return (k[1] ? (x << 1) : 17'd0) + (k[0] ? x : 17'd0);      // k * x, k = 0..3
    endfunction
    logic [16:0] st_row_b;
    logic [3:0]  st_cnt;
    assign st_row_b = 17'(i_desc.w_in) * 17'(i_desc.c_in);       // mot bo nhan, chi dung luc start
    assign st_cnt   = 4'(i_desc.r) * 4'(i_desc.s);

    // ---- chia 1 kenh: q / count bang nhan nghich dao ----
    logic signed [15:0] a_l, q_l;
    logic [10:0]        mag;
    logic [27:0]        prod;
    logic signed [11:0] y_l;
    logic [7:0]         res_l;
    always_comb begin
        a_l  = acc[lane];
        q_l  = (a_l > 0) ? a_l + 16'(half) : a_l - 16'(half);
        mag  = (q_l < 0) ? 11'(-q_l) : 11'(q_l);
        prod = 28'(mag) * 28'(mrec);
        y_l  = (q_l < 0) ? -$signed({1'b0, prod[26:16]}) : $signed({1'b0, prod[26:16]});
        if (y_l < amin)      res_l = amin;
        else if (y_l > amax) res_l = amax;
        else                 res_l = y_l[7:0];
    end

    always_ff @(posedge i_clk or posedge i_reset) begin
        if (i_reset) begin
            st <= S_IDLE; r_k <= '0; s_k <= '0; oy <= '0; ox <= '0; h_out <= '0; w_out <= '0;
            g <= '0; n_g <= '0; pr <= '0; pc <= '0; lane <= '0; rd_d <= 1'b0;
            amin <= '0; amax <= '0; half <= '0; mrec <= '0; res_q <= '0;
            cin_b <= '0; row_b <= '0; sx_b <= '0; sy_b <= '0;
            rowbase <= '0; pix0 <= '0; grp <= '0; rd_row <= '0; rd_addr <= '0; wr_addr <= '0;
            o_done <= 1'b0; o_sram_we <= 1'b0; o_sram_waddr <= '0; o_sram_wdata <= '0; o_sram_wmask <= '0;
            for (int c = 0; c < 16; c++) acc[c] <= '0;
        end else begin
            o_done <= 1'b0; o_sram_we <= 1'b0;
            rd_d   <= (st == S_RD);
            if (rd_d)                                   // cong don tu vua doc
                for (int c = 0; c < 16; c++) acc[c] <= acc[c] + $signed(i_sram_rdata[c]);
            case (st)
                S_IDLE: if (i_start) begin
                    r_k <= i_desc.r; s_k <= i_desc.s;
                    oy <= '0; ox <= '0; g <= '0; pr <= '0; pc <= '0;
                    h_out <= f_h_out(i_desc); w_out <= f_w_out(i_desc);
                    n_g <= i_desc.c_in[8:4];
                    amin <= $signed(i_desc.act_min); amax <= $signed(i_desc.act_max);
                    half <= 3'(st_cnt >> 1);
                    case (st_cnt)
                        4'd1:    mrec <= 17'd65536;
                        4'd2:    mrec <= 17'd32768;
                        4'd3:    mrec <= 17'd21846;
                        4'd4:    mrec <= 17'd16384;
                        4'd5:    mrec <= 17'd13108;
                        4'd6:    mrec <= 17'd10923;
                        4'd7:    mrec <= 17'd9363;
                        4'd8:    mrec <= 17'd8192;
                        default: mrec <= 17'd7282;        // 9
                    endcase
                    cin_b <= 17'(i_desc.c_in);
                    row_b <= st_row_b;
                    sx_b  <= mul_small(i_desc.stride, 17'(i_desc.c_in));
                    sy_b  <= mul_small(i_desc.stride, st_row_b);
                    rowbase <= 17'(i_desc.act_in_base); pix0 <= 17'(i_desc.act_in_base);
                    grp     <= 17'(i_desc.act_in_base);
                    rd_row  <= 17'(i_desc.act_in_base); rd_addr <= 17'(i_desc.act_in_base);
                    wr_addr <= 17'(i_desc.act_out_base);
                    for (int c = 0; c < 16; c++) acc[c] <= '0;
                    st <= S_RD;
                end
                S_RD: begin                              // mot tu moi chu ky
                    if (pc == s_k - 2'd1) begin
                        pc <= '0;
                        if (pr == r_k - 2'd1) begin pr <= '0; st <= S_LAST; end
                        else begin
                            pr <= pr + 2'd1;
                            rd_row <= rd_row + row_b; rd_addr <= rd_row + row_b;
                        end
                    end else begin
                        pc <= pc + 2'd1; rd_addr <= rd_addr + cin_b;
                    end
                end
                S_LAST: begin lane <= '0; st <= S_DIV; end    // tu cuoi dang duoc cong don
                S_DIV: begin                             // 16 chu ky: mot kenh moi chu ky
                    res_q[lane] <= res_l;
                    lane <= lane + 4'd1;
                    if (lane == 4'd15) st <= S_WR;
                end
                S_WR: begin
                    o_sram_we <= 1'b1; o_sram_waddr <= wr_addr[15:4];
                    o_sram_wdata <= res_q; o_sram_wmask <= 16'hFFFF;
                    wr_addr <= wr_addr + 17'd16;
                    for (int c = 0; c < 16; c++) acc[c] <= '0;
                    if (g == n_g - 5'd1) begin
                        g <= '0;
                        if (ox == w_out - 8'd1) begin
                            ox <= '0;
                            if (oy == h_out - 8'd1) st <= S_DONE;
                            else begin
                                oy <= oy + 8'd1;
                                rowbase <= rowbase + sy_b; pix0 <= rowbase + sy_b; grp <= rowbase + sy_b;
                                rd_row <= rowbase + sy_b; rd_addr <= rowbase + sy_b;
                                st <= S_RD;
                            end
                        end else begin
                            ox <= ox + 8'd1;
                            pix0 <= pix0 + sx_b; grp <= pix0 + sx_b;
                            rd_row <= pix0 + sx_b; rd_addr <= pix0 + sx_b;
                            st <= S_RD;
                        end
                    end else begin
                        g <= g + 5'd1;
                        grp <= grp + 17'd16; rd_row <= grp + 17'd16; rd_addr <= grp + 17'd16;
                        st <= S_RD;
                    end
                end
                S_DONE: begin o_done <= 1'b1; st <= S_IDLE; end
                default: st <= S_IDLE;
            endcase
        end
    end

endmodule : pool_unit
