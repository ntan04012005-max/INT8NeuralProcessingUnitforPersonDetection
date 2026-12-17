// layer_ctrl.sv -- may trang thai chay tung lop theo bang descriptor (Muc 6.2)
// By: Huynh Trung Kien (ban tham chieu; ban cua B o thuc_hien/npu_ctrl/)
`timescale 1ns / 1ps

// Voi moi lop (conv / depthwise / pointwise):
//   FETCH -> CFG (cho i_mac_idle, xung cfg_load + bat writeback)
//   -> voi moi tile cot: DRAIN (cho i_mac_idle) -> LOAD (loader) -> STREAM (addr_gen)
//   -> WAIT_WB (cho writeback ghi du ket qua)
// Lop average pool (kind = 3): FETCH -> POOL (pool_unit), khong dung khoi A.
// Khong bao gio ra lenh nap hay doi cau hinh khi i_mac_idle = 0 (IF-1, IF-2, IF-4).
// Het bang descriptor: o_done = 1 (giu muc toi lan i_start sau).

module layer_ctrl
    import npu_ctrl_pkg::*;
(
    input  logic          i_clk,
    input  logic          i_reset,
    input  logic          i_start,
    input  logic [4:0]    i_n_layers,
    output logic          o_done,
    output logic          o_busy,

    output logic          o_desc_re,
    output logic [4:0]    o_desc_addr,
    input  desc_t         i_desc,
    output desc_t         o_desc_cur,

    // IF-1 (sang A)
    output logic          o_cfg_load,
    output logic          o_cfg_mode_b,
    output logic [7:0]    o_cfg_in_zp,
    output logic [7:0]    o_cfg_out_zp,
    output logic [7:0]    o_cfg_act_min,
    output logic [7:0]    o_cfg_act_max,
    // IF-6
    input  logic          i_mac_idle,
    output logic          o_pf_clr,

    output logic          o_ld_start,
    input  logic          i_ld_done,
    output logic          o_ag_start,
    input  logic          i_ag_done,
    output logic [3:0]    o_ct,
    output logic          o_wb_start,
    input  logic          i_wb_done,
    output logic          o_pool_start,
    input  logic          i_pool_done
);

    typedef enum logic [3:0] {S_IDLE, S_FETCH, S_FWAIT, S_CFG, S_DRAIN, S_LOAD, S_STREAM,
                              S_WAIT_WB, S_POOL, S_NEXT, S_DONE} st_t;
    st_t st;

    logic [4:0] idx, n_layers;
    logic [4:0] n_ct;                     // 1..16 tile cot

    assign o_desc_re   = (st == S_FETCH);
    assign o_desc_addr = idx;
    assign o_busy      = (st != S_IDLE) && (st != S_DONE);
    assign o_done      = (st == S_DONE);

    assign o_cfg_mode_b  = (o_desc_cur.kind == K_DW);
    assign o_cfg_in_zp   = o_desc_cur.in_zp;
    assign o_cfg_out_zp  = o_desc_cur.out_zp;
    assign o_cfg_act_min = o_desc_cur.act_min;
    assign o_cfg_act_max = o_desc_cur.act_max;

    always_ff @(posedge i_clk or posedge i_reset) begin
        if (i_reset) begin
            st <= S_IDLE; idx <= '0; n_layers <= '0; n_ct <= '0; o_ct <= '0; o_desc_cur <= '0;
            o_cfg_load <= 1'b0; o_pf_clr <= 1'b0; o_ld_start <= 1'b0; o_ag_start <= 1'b0;
            o_wb_start <= 1'b0; o_pool_start <= 1'b0;
        end else begin
            o_cfg_load <= 1'b0; o_pf_clr <= 1'b0; o_ld_start <= 1'b0; o_ag_start <= 1'b0;
            o_wb_start <= 1'b0; o_pool_start <= 1'b0;
            case (st)
                S_IDLE, S_DONE: if (i_start) begin
                    idx <= '0; n_layers <= i_n_layers; o_pf_clr <= 1'b1;
                    st <= (i_n_layers == 0) ? S_DONE : S_FETCH;
                end
                S_FETCH: st <= S_FWAIT;                       // doc descriptor (tre 1 chu ky)
                S_FWAIT: begin
                    o_desc_cur <= i_desc;
                    n_ct <= f_c_tiles(i_desc);
                    o_ct <= '0;
                    if (i_desc.kind == K_POOL) begin o_pool_start <= 1'b1; st <= S_POOL; end
                    else st <= S_CFG;
                end
                S_CFG: if (i_mac_idle) begin                  // doi cau hinh chi khi A ranh
                    o_cfg_load <= 1'b1; o_wb_start <= 1'b1;
                    st <= S_DRAIN;
                end
                S_DRAIN: if (i_mac_idle && !o_cfg_load) begin
                    o_ld_start <= 1'b1; st <= S_LOAD;
                end
                S_LOAD: if (i_ld_done) begin
                    o_ag_start <= 1'b1; st <= S_STREAM;
                end
                S_STREAM: if (i_ag_done) begin
                    if ({1'b0, o_ct} == n_ct - 5'd1) st <= S_WAIT_WB;
                    else begin o_ct <= o_ct + 4'd1; st <= S_DRAIN; end
                end
                S_WAIT_WB: if (i_wb_done && !o_wb_start) st <= S_NEXT;
                S_POOL: if (i_pool_done) st <= S_NEXT;
                S_NEXT: begin
                    if (idx == n_layers - 5'd1) st <= S_DONE;
                    else begin idx <= idx + 5'd1; st <= S_FETCH; end
                end
                default: st <= S_IDLE;
            endcase
        end
    end

endmodule : layer_ctrl
