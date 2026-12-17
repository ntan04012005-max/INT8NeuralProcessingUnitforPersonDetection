// npu_top.sv -- ghep khoi dieu khien (B, npu_ctrl) va khoi tinh toan (A, npu_datapath)
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Hai khoi noi thang voi nhau qua IF-1 ... IF-6 (cung ten, dao tien to i_/o_).
// Ben ngoai chi con cong host (nap anh, trong so, tham so, descriptor; doc ket qua),
// lenh chay toan mang va cac bo dem hieu nang cua A.

module npu_top
    import npu_if_pkg::*;
#(
    parameter bit PIPE_MUL  = 1'b1,
    parameter bit ZERO_GATE = 1'b1,
    parameter bit BYPASS    = 1'b1,
    parameter int OB_DEPTH  = 16
) (
    input  logic          i_clk,
    input  logic          i_reset,
    input  logic          i_host_we,
    input  logic          i_host_re,
    input  logic [1:0]    i_host_sel,
    input  logic [17:0]   i_host_addr,
    input  logic [31:0]   i_host_wdata,
    output logic [31:0]   o_host_rdata,
    input  logic          i_start,
    input  logic [4:0]    i_n_layers,
    output logic          o_done,
    output logic          o_busy,
    output logic [4:0]    o_layer,
    output logic [31:0]   o_pf_beats,
    output logic [31:0]   o_pf_active,
    output logic [31:0]   o_pf_stall,
    output logic [31:0]   o_pf_bypass,
    // [BAN KIT] quan sat cong ghi Activation SRAM (checksum tren kit)
    output logic          o_dbg_act_we,
    output logic [11:0]   o_dbg_act_waddr,
    output logic [127:0]  o_dbg_act_wdata,
    output logic [15:0]   o_dbg_act_wmask
);

    // ---- day noi IF-1 ... IF-6 ----
    logic                              cfg_load, cfg_mode_b;
    logic [DW-1:0]                     cfg_in_zp, cfg_out_zp, cfg_act_min, cfg_act_max;
    logic                              wl_we;
    logic [RW-1:0]                     wl_row;
    logic [KW-1:0]                     wl_kslot;
    logic [COLS-1:0][DW-1:0]           wl_data;
    logic                              bt_valid, bt_ready, bt_k_first, bt_k_last;
    logic [ROWS-1:0]                   bt_row_en;
    logic [COLS-1:0]                   bt_col_en;
    logic [KW-1:0]                     bt_kslot;
    logic [ROWS-1:0][DW-1:0]           bt_act_row;
    logic [1:0]                        bt_ncol;
    logic [2:0][2:0][COLS-1:0][DW-1:0] bt_act_col;
    logic                              pl_we;
    logic [$clog2(COLS)-1:0]           pl_lane;
    logic [PSUM_W-1:0]                 pl_bias;
    logic [M0_W-1:0]                   pl_m0;
    logic [SH_W-1:0]                   pl_shift;
    logic                              ob_valid, ob_ready;
    logic [COLS-1:0][DW-1:0]           ob_data;
    logic [COLS-1:0]                   ob_mask;
    logic                              mac_idle, pf_clr;

    npu_ctrl u_ctrl (
        .i_clk(i_clk), .i_reset(i_reset),
        .i_host_we(i_host_we), .i_host_re(i_host_re), .i_host_sel(i_host_sel), .i_host_addr(i_host_addr),
        .i_host_wdata(i_host_wdata), .o_host_rdata(o_host_rdata), .i_start(i_start),
        .i_n_layers(i_n_layers), .o_done(o_done), .o_busy(o_busy), .o_layer(o_layer),
        .o_cfg_load(cfg_load), .o_cfg_mode_b(cfg_mode_b), .o_cfg_in_zp(cfg_in_zp), .o_cfg_out_zp(cfg_out_zp),
        .o_cfg_act_min(cfg_act_min), .o_cfg_act_max(cfg_act_max),
        .o_wl_we(wl_we), .o_wl_row(wl_row), .o_wl_kslot(wl_kslot), .o_wl_data(wl_data),
        .o_bt_valid(bt_valid), .i_bt_ready(bt_ready), .o_bt_row_en(bt_row_en), .o_bt_col_en(bt_col_en),
        .o_bt_kslot(bt_kslot), .o_bt_k_first(bt_k_first), .o_bt_k_last(bt_k_last),
        .o_bt_act_row(bt_act_row), .o_bt_ncol(bt_ncol), .o_bt_act_col(bt_act_col),
        .o_pl_we(pl_we), .o_pl_lane(pl_lane), .o_pl_bias(pl_bias), .o_pl_m0(pl_m0), .o_pl_shift(pl_shift),
        .i_ob_valid(ob_valid), .o_ob_ready(ob_ready), .i_ob_data(ob_data), .i_ob_mask(ob_mask),
        .i_mac_idle(mac_idle), .o_pf_clr(pf_clr),
        .o_dbg_act_we(o_dbg_act_we), .o_dbg_act_waddr(o_dbg_act_waddr),
        .o_dbg_act_wdata(o_dbg_act_wdata), .o_dbg_act_wmask(o_dbg_act_wmask)
    );

    npu_datapath #(.PIPE_MUL(PIPE_MUL), .ZERO_GATE(ZERO_GATE), .BYPASS(BYPASS), .OB_DEPTH(OB_DEPTH)) u_dp (
        .i_clk(i_clk), .i_reset(i_reset),
        .i_cfg_load(cfg_load), .i_cfg_mode_b(cfg_mode_b), .i_cfg_in_zp(cfg_in_zp), .i_cfg_out_zp(cfg_out_zp),
        .i_cfg_act_min(cfg_act_min), .i_cfg_act_max(cfg_act_max),
        .i_wl_we(wl_we), .i_wl_row(wl_row), .i_wl_kslot(wl_kslot), .i_wl_data(wl_data),
        .i_bt_valid(bt_valid), .o_bt_ready(bt_ready), .i_bt_row_en(bt_row_en), .i_bt_col_en(bt_col_en),
        .i_bt_kslot(bt_kslot), .i_bt_k_first(bt_k_first), .i_bt_k_last(bt_k_last),
        .i_bt_act_row(bt_act_row), .i_bt_ncol(bt_ncol), .i_bt_act_col(bt_act_col),
        .i_pl_we(pl_we), .i_pl_lane(pl_lane), .i_pl_bias(pl_bias), .i_pl_m0(pl_m0), .i_pl_shift(pl_shift),
        .o_ob_valid(ob_valid), .i_ob_ready(ob_ready), .o_ob_data(ob_data), .o_ob_mask(ob_mask),
        .o_mac_idle(mac_idle), .i_pf_clr(pf_clr),
        .o_pf_beats(o_pf_beats), .o_pf_active(o_pf_active), .o_pf_stall(o_pf_stall), .o_pf_bypass(o_pf_bypass)
    );

endmodule : npu_top
