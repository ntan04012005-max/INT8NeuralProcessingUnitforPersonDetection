// loader.sv -- nap trong so (IF-2) roi tham so requant (IF-4) cho mot tile cot (Muc 6.6)
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Weight SRAM do script xep san dung thu tu nap: lop -> tile cot -> K-slot t ->
// hang r, moi tu 16 byte = trong so PE[r][0..15] (hang/cot thieu = 0):
//     dia chi = w_base + (ct * k_tiles + t) * 16 + r
// Param SRAM: muc = {n[68:64], M0[63:32], bias[31:0]}, dia chi = p_base + ct*16 + lan.
// Loader chi la bo dem dia chi tuan tu; SRAM tra du lieu tre 1 chu ky nen cac
// tin hieu ghi IF-2 / IF-4 (we, hang, slot, lan) duoc lam tre 1 chu ky cho khop.
// Chi chay khi layer_ctrl da cho o_mac_idle = 1 (hop dong IF-2, IF-4).

module loader
    import npu_if_pkg::*, npu_ctrl_pkg::*;
(
    input  logic                     i_clk,
    input  logic                     i_reset,
    input  logic                     i_start,     // xung: nap tile i_ct
    input  logic [3:0]               i_ct,
    input  desc_t                    i_desc,
    output logic                     o_done,      // xung: da nap xong

    output logic                     o_w_re,
    output logic [AW_W-1:0]          o_w_raddr,
    input  logic [15:0][7:0]         i_w_rdata,
    output logic                     o_p_re,
    output logic [AW_P-1:0]          o_p_raddr,
    input  logic [95:0]              i_p_rdata,   // {.., n, M0, bias}

    // IF-2
    output logic                     o_wl_we,
    output logic [RW-1:0]            o_wl_row,
    output logic [KW-1:0]            o_wl_kslot,
    output logic [COLS-1:0][DW-1:0]  o_wl_data,
    // IF-4
    output logic                     o_pl_we,
    output logic [3:0]               o_pl_lane,
    output logic [PSUM_W-1:0]        o_pl_bias,
    output logic [M0_W-1:0]          o_pl_m0,
    output logic [SH_W-1:0]          o_pl_shift
);

    typedef enum logic [1:0] {S_IDLE, S_W, S_P, S_END} st_t;
    st_t st;

    logic [8:0]  wcnt, wtot;          // so tu trong so da doc / tong (k_tiles*16 <= 256)
    logic [4:0]  pcnt;                // lan tham so da doc (0..16)
    logic [AW_W-1:0] wbase_t;         // tu dau cua tile
    logic [AW_P-1:0] pbase_t;

    // tre 1 chu ky cho khop du lieu SRAM
    logic        w_d, p_d;
    logic [8:0]  wcnt_d;
    logic [3:0]  pcnt_d;

    always_ff @(posedge i_clk or posedge i_reset) begin
        if (i_reset) begin
            st <= S_IDLE; wcnt <= '0; wtot <= '0; pcnt <= '0;
            wbase_t <= '0; pbase_t <= '0;
            w_d <= 1'b0; p_d <= 1'b0; wcnt_d <= '0; pcnt_d <= '0;
        end else begin
            w_d <= 1'b0; p_d <= 1'b0;
            case (st)
                S_IDLE: if (i_start) begin
                    wtot    <= 9'(f_k_tiles(i_desc) * 16);
                    wbase_t <= i_desc.w_base + int'(i_ct) * f_k_tiles(i_desc) * 16;   // cat ve AW_W bit khi gan
                    pbase_t <= i_desc.p_base + int'(i_ct) * 16;
                    wcnt    <= '0; pcnt <= '0;
                    st      <= S_W;
                end
                S_W: begin
                    w_d <= 1'b1; wcnt_d <= wcnt;
                    if (wcnt + 9'd1 == wtot) st <= S_P;
                    wcnt <= wcnt + 9'd1;
                end
                S_P: begin
                    p_d <= 1'b1; pcnt_d <= pcnt[3:0];
                    if (pcnt == 5'd15) st <= S_END;
                    pcnt <= pcnt + 5'd1;
                end
                S_END: st <= S_IDLE;           // tham so cuoi dang duoc ghi trong chu ky nay
            endcase
        end
    end

    assign o_w_re    = (st == S_W);
    assign o_w_raddr = wbase_t + wcnt;
    assign o_p_re    = (st == S_P);
    assign o_p_raddr = pbase_t + pcnt;
    assign o_done    = (st == S_END);

    // IF-2: hang = wcnt % 16, slot = wcnt / 16
    assign o_wl_we    = w_d;
    assign o_wl_row   = wcnt_d[3:0];
    assign o_wl_kslot = wcnt_d[7:4];
    assign o_wl_data  = i_w_rdata;
    // IF-4
    assign o_pl_we    = p_d;
    assign o_pl_lane  = pcnt_d;
    assign o_pl_bias  = i_p_rdata[31:0];
    assign o_pl_m0    = i_p_rdata[63:32];
    assign o_pl_shift = i_p_rdata[68:64];

endmodule : loader
