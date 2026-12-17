// npu_ctrl.sv -- khoi top phia B (ban tham chieu): dieu khien + bo nho (Muc 6.8)
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Ghep layer_ctrl, addr_gen, loader, writeback, pool_unit, line buffer va 4 SRAM:
//   Activation SRAM  4096 x 16 byte   (act_sram)
//   Weight SRAM     16384 x 16 byte   (anh do script xep san)
//   Param SRAM       4096 x 12 byte   ({n, M0, bias}, 69 bit dung)
//   Descriptor        32 x 20 byte    (140 bit dung)
// Bo cong IF-1 ... IF-6 dao chieu so voi npu_datapath, gom ca 3 thay doi da chot
// (o_cfg_in_zp, o_bt_ncol + o_bt_act_col, i_pf_bypass khong dung o day).
//
// CONG HOST (testbench / sau nay la DMA): chi dung khi o_busy = 0.
//   i_host_sel: 0 = Activation, 1 = Weight, 2 = Param, 3 = Descriptor
//   i_host_addr: chi so TU 32 BIT trong vung
//       Act / Weight / Param: muc = addr >> 2, tu 32 bit thu (addr & 3) trong muc
//       Descriptor          : muc = addr >> 3, tu 32 bit thu (addr & 7) (0..4)
//   i_host_re: doc mot tu 32 bit, o_host_rdata co o chu ky ke tiep.

module npu_ctrl
    import npu_if_pkg::*, npu_ctrl_pkg::*;
(
    input  logic                              i_clk,
    input  logic                              i_reset,

    // ---- cong host ----
    input  logic                              i_host_we,
    input  logic                              i_host_re,
    input  logic [1:0]                        i_host_sel,
    input  logic [17:0]                       i_host_addr,
    input  logic [31:0]                       i_host_wdata,
    output logic [31:0]                       o_host_rdata,
    input  logic                              i_start,
    input  logic [4:0]                        i_n_layers,
    output logic                              o_done,
    output logic                              o_busy,
    output logic [4:0]                        o_layer,       // lop dang chay (theo doi)

    // ---- IF-1 ----
    output logic                              o_cfg_load,
    output logic                              o_cfg_mode_b,
    output logic [DW-1:0]                     o_cfg_in_zp,
    output logic [DW-1:0]                     o_cfg_out_zp,
    output logic [DW-1:0]                     o_cfg_act_min,
    output logic [DW-1:0]                     o_cfg_act_max,
    // ---- IF-2 ----
    output logic                              o_wl_we,
    output logic [RW-1:0]                     o_wl_row,
    output logic [KW-1:0]                     o_wl_kslot,
    output logic [COLS-1:0][DW-1:0]           o_wl_data,
    // ---- IF-3 ----
    output logic                              o_bt_valid,
    input  logic                              i_bt_ready,
    output logic [ROWS-1:0]                   o_bt_row_en,
    output logic [COLS-1:0]                   o_bt_col_en,
    output logic [KW-1:0]                     o_bt_kslot,
    output logic                              o_bt_k_first,
    output logic                              o_bt_k_last,
    output logic [ROWS-1:0][DW-1:0]           o_bt_act_row,
    output logic [1:0]                        o_bt_ncol,
    output logic [2:0][2:0][COLS-1:0][DW-1:0] o_bt_act_col,
    // ---- IF-4 ----
    output logic                              o_pl_we,
    output logic [$clog2(COLS)-1:0]           o_pl_lane,
    output logic [PSUM_W-1:0]                 o_pl_bias,
    output logic [M0_W-1:0]                   o_pl_m0,
    output logic [SH_W-1:0]                   o_pl_shift,
    // ---- IF-5 ----
    input  logic                              i_ob_valid,
    output logic                              o_ob_ready,
    input  logic [COLS-1:0][DW-1:0]           i_ob_data,
    input  logic [COLS-1:0]                   i_ob_mask,
    // ---- IF-6 ----
    input  logic                              i_mac_idle,
    output logic                              o_pf_clr,
    // [BAN KIT] quan sat cong ghi Activation SRAM (cho checksum tren kit; khong doi chuc nang)
    output logic                              o_dbg_act_we,
    output logic [AW_ACT-1:0]                 o_dbg_act_waddr,
    output logic [15:0][7:0]                  o_dbg_act_wdata,
    output logic [15:0]                       o_dbg_act_wmask
);

    // ================= khoi dieu khien =================
    desc_t desc_rd, desc_cur;
    logic  desc_re;
    logic [4:0] desc_addr;
    logic  ld_start, ld_done, ag_start, ag_done, wb_start, wb_done, pool_start, pool_done;
    logic [3:0] ct;

    layer_ctrl u_lc (
        .i_clk(i_clk), .i_reset(i_reset), .i_start(i_start), .i_n_layers(i_n_layers),
        .o_done(o_done), .o_busy(o_busy),
        .o_desc_re(desc_re), .o_desc_addr(desc_addr), .i_desc(desc_rd), .o_desc_cur(desc_cur),
        .o_cfg_load(o_cfg_load), .o_cfg_mode_b(o_cfg_mode_b), .o_cfg_in_zp(o_cfg_in_zp),
        .o_cfg_out_zp(o_cfg_out_zp), .o_cfg_act_min(o_cfg_act_min), .o_cfg_act_max(o_cfg_act_max),
        .i_mac_idle(i_mac_idle), .o_pf_clr(o_pf_clr),
        .o_ld_start(ld_start), .i_ld_done(ld_done), .o_ag_start(ag_start), .i_ag_done(ag_done),
        .o_ct(ct), .o_wb_start(wb_start), .i_wb_done(wb_done),
        .o_pool_start(pool_start), .i_pool_done(pool_done)
    );
    assign o_layer = desc_addr;

    // ================= bo nho =================
    // Activation SRAM
    logic                act_re, act_we;
    logic [AW_ACT-1:0]   act_raddr, act_waddr;
    logic [15:0][7:0]    act_rdata, act_wdata;
    logic [15:0]         act_wmask;
    act_sram u_act (.i_clk(i_clk), .i_re(act_re), .i_raddr(act_raddr), .o_rdata(act_rdata),
                    .i_we(act_we), .i_waddr(act_waddr), .i_wdata(act_wdata), .i_wmask(act_wmask));

    // Weight SRAM
    logic                w_re, w_we;
    logic [AW_W-1:0]     w_raddr, w_waddr;
    logic [15:0][7:0]    w_rdata, w_wdata;
    logic [15:0]         w_wmask;
    ram_1r1w #(.BYTES(16), .DEPTH(1 << AW_W)) u_wsram (
        .i_clk(i_clk), .i_re(w_re), .i_raddr(w_raddr), .o_rdata(w_rdata),
        .i_we(w_we), .i_waddr(w_waddr), .i_wdata(w_wdata), .i_wmask(w_wmask));

    // Param SRAM
    logic                p_re, p_we;
    logic [AW_P-1:0]     p_raddr, p_waddr;
    logic [95:0]         p_rdata, p_wdata;
    logic [11:0]         p_wmask;
    ram_1r1w #(.BYTES(12), .DEPTH(1 << AW_P)) u_psram (
        .i_clk(i_clk), .i_re(p_re), .i_raddr(p_raddr), .o_rdata(p_rdata),
        .i_we(p_we), .i_waddr(p_waddr), .i_wdata(p_wdata), .i_wmask(p_wmask));

    // Descriptor
    logic                d_re, d_we;
    logic [4:0]          d_raddr, d_waddr;
    logic [159:0]        d_rdata, d_wdata;
    logic [19:0]         d_wmask;
    ram_1r1w #(.BYTES(20), .DEPTH(32)) u_dsram (
        .i_clk(i_clk), .i_re(d_re), .i_raddr(d_raddr), .o_rdata(d_rdata),
        .i_we(d_we), .i_waddr(d_waddr), .i_wdata(d_wdata), .i_wmask(d_wmask));
    assign desc_rd = d_rdata[139:0];

    // Line buffer
    logic                lb_we, lb_re;
    logic [1:0]          lb_wbank;
    logic [LB_AW-1:0]    lb_waddr, lb_raddr;
    logic [15:0][7:0]    lb_wdata;
    logic [2:0][15:0][7:0] lb_rdata;
    line_buffer u_lb (.i_clk(i_clk), .i_we(lb_we), .i_wbank(lb_wbank), .i_waddr(lb_waddr),
                      .i_wdata(lb_wdata), .i_re(lb_re), .i_raddr(lb_raddr), .o_rdata(lb_rdata));

    // ================= cac khoi xu ly =================
    logic                ag_re, pl_re_unused;
    logic [AW_ACT-1:0]   ag_raddr;
    addr_gen u_ag (
        .i_clk(i_clk), .i_reset(i_reset), .i_start(ag_start), .i_ct(ct), .i_desc(desc_cur),
        .o_done(ag_done),
        .o_sram_re(ag_re), .o_sram_raddr(ag_raddr), .i_sram_rdata(act_rdata),
        .o_lb_we(lb_we), .o_lb_wbank(lb_wbank), .o_lb_waddr(lb_waddr), .o_lb_wdata(lb_wdata),
        .o_lb_re(lb_re), .o_lb_raddr(lb_raddr), .i_lb_rdata(lb_rdata),
        .o_bt_valid(o_bt_valid), .i_bt_ready(i_bt_ready), .o_bt_row_en(o_bt_row_en),
        .o_bt_col_en(o_bt_col_en), .o_bt_kslot(o_bt_kslot), .o_bt_k_first(o_bt_k_first),
        .o_bt_k_last(o_bt_k_last), .o_bt_act_row(o_bt_act_row), .o_bt_ncol(o_bt_ncol),
        .o_bt_act_col(o_bt_act_col)
    );

    logic                ld_w_re, ld_p_re;
    logic [AW_W-1:0]     ld_w_raddr;
    logic [AW_P-1:0]     ld_p_raddr;
    loader u_ld (
        .i_clk(i_clk), .i_reset(i_reset), .i_start(ld_start), .i_ct(ct), .i_desc(desc_cur),
        .o_done(ld_done),
        .o_w_re(ld_w_re), .o_w_raddr(ld_w_raddr), .i_w_rdata(w_rdata),
        .o_p_re(ld_p_re), .o_p_raddr(ld_p_raddr), .i_p_rdata(p_rdata),
        .o_wl_we(o_wl_we), .o_wl_row(o_wl_row), .o_wl_kslot(o_wl_kslot), .o_wl_data(o_wl_data),
        .o_pl_we(o_pl_we), .o_pl_lane(o_pl_lane), .o_pl_bias(o_pl_bias), .o_pl_m0(o_pl_m0),
        .o_pl_shift(o_pl_shift)
    );

    logic                wb_we;
    logic [AW_ACT-1:0]   wb_waddr;
    logic [15:0][7:0]    wb_wdata;
    logic [15:0]         wb_wmask;
    writeback u_wb (
        .i_clk(i_clk), .i_reset(i_reset), .i_start(wb_start), .i_desc(desc_cur), .o_done(wb_done),
        .i_ob_valid(i_ob_valid), .o_ob_ready(o_ob_ready), .i_ob_data(i_ob_data), .i_ob_mask(i_ob_mask),
        .o_sram_we(wb_we), .o_sram_waddr(wb_waddr), .o_sram_wdata(wb_wdata), .o_sram_wmask(wb_wmask)
    );

    logic                po_re, po_we;
    logic [AW_ACT-1:0]   po_raddr, po_waddr;
    logic [15:0][7:0]    po_wdata;
    logic [15:0]         po_wmask;
    pool_unit u_pool (
        .i_clk(i_clk), .i_reset(i_reset), .i_start(pool_start), .i_desc(desc_cur), .o_done(pool_done),
        .o_sram_re(po_re), .o_sram_raddr(po_raddr), .i_sram_rdata(act_rdata),
        .o_sram_we(po_we), .o_sram_waddr(po_waddr), .o_sram_wdata(po_wdata), .o_sram_wmask(po_wmask)
    );

    // ================= cong host + chon nguon cho tung SRAM =================
    logic        h_we, h_re;
    logic [1:0]  h_lane2;
    assign h_we = i_host_we && !o_busy;
    assign h_re = i_host_re && !o_busy;

    // du lieu 32 bit cua host dat vao dung lan trong tu rong
    logic [15:0][7:0] h_w16;
    logic [15:0]      h_m16;
    // [BAN KIT] viet bang case chi so hang: Quartus 25.1 bi crash voi "x[4*bien +: 4] = ..."
    always_comb begin
        h_w16 = '0; h_m16 = '0;
        case (i_host_addr[1:0])
            2'd0:    begin h_w16[3:0]   = i_host_wdata; h_m16[3:0]   = 4'hF; end
            2'd1:    begin h_w16[7:4]   = i_host_wdata; h_m16[7:4]   = 4'hF; end
            2'd2:    begin h_w16[11:8]  = i_host_wdata; h_m16[11:8]  = 4'hF; end
            default: begin h_w16[15:12] = i_host_wdata; h_m16[15:12] = 4'hF; end
        endcase
    end

    always_comb begin
        // Activation
        act_re    = ag_re | po_re | (h_re && i_host_sel == 2'd0);
        act_raddr = ag_re ? ag_raddr : po_re ? po_raddr : i_host_addr[AW_ACT+1:2];
        act_we    = wb_we | po_we | (h_we && i_host_sel == 2'd0);
        act_waddr = wb_we ? wb_waddr : po_we ? po_waddr : i_host_addr[AW_ACT+1:2];
        act_wdata = wb_we ? wb_wdata : po_we ? po_wdata : h_w16;
        act_wmask = wb_we ? wb_wmask : po_we ? po_wmask : h_m16;
        // Weight
        w_re    = ld_w_re | (h_re && i_host_sel == 2'd1);
        w_raddr = ld_w_re ? ld_w_raddr : i_host_addr[AW_W+1:2];
        w_we    = h_we && i_host_sel == 2'd1;
        w_waddr = i_host_addr[AW_W+1:2];
        w_wdata = h_w16;
        w_wmask = h_m16;
        // Param (3 tu 32 bit moi muc)
        p_re    = ld_p_re | (h_re && i_host_sel == 2'd2);
        p_raddr = ld_p_re ? ld_p_raddr : i_host_addr[AW_P+1:2];
        p_we    = h_we && i_host_sel == 2'd2 && i_host_addr[1:0] != 2'd3;
        p_waddr = i_host_addr[AW_P+1:2];
        p_wdata = h_w16[11:0];
        p_wmask = h_m16[11:0];
        // Descriptor (5 tu 32 bit moi muc)
        d_re    = desc_re | (h_re && i_host_sel == 2'd3);
        d_raddr = desc_re ? desc_addr : i_host_addr[7:3];
        d_we    = h_we && i_host_sel == 2'd3 && i_host_addr[2:0] < 3'd5;
        d_waddr = i_host_addr[7:3];
        d_wdata = '0; d_wmask = '0;
        case (i_host_addr[2:0])                            // [BAN KIT] chi so hang
            3'd0:    begin d_wdata[31:0]    = i_host_wdata; d_wmask[3:0]   = 4'hF; end
            3'd1:    begin d_wdata[63:32]   = i_host_wdata; d_wmask[7:4]   = 4'hF; end
            3'd2:    begin d_wdata[95:64]   = i_host_wdata; d_wmask[11:8]  = 4'hF; end
            3'd3:    begin d_wdata[127:96]  = i_host_wdata; d_wmask[15:12] = 4'hF; end
            3'd4:    begin d_wdata[159:128] = i_host_wdata; d_wmask[19:16] = 4'hF; end
            default: ;                                     // 5..7: d_we = 0, khong ghi
        endcase
    end

    // doc host: chon tu 32 bit o chu ky sau
    logic [1:0] rsel_q;
    logic [2:0] rlane_q;
    always_ff @(posedge i_clk or posedge i_reset) begin
        if (i_reset) begin rsel_q <= '0; rlane_q <= '0; end
        else if (h_re) begin
            rsel_q  <= i_host_sel;
            rlane_q <= (i_host_sel == 2'd3) ? i_host_addr[2:0] : {1'b0, i_host_addr[1:0]};
        end
    end
    // [BAN KIT] chon tu 32 bit bang case chi so hang (cung y nghia ban mo phong)
    logic [31:0] r_act, r_w, r_p, r_d;
    always_comb begin
        case (rlane_q[1:0])
            2'd0:    begin r_act = act_rdata[3:0];   r_w = w_rdata[3:0];   end
            2'd1:    begin r_act = act_rdata[7:4];   r_w = w_rdata[7:4];   end
            2'd2:    begin r_act = act_rdata[11:8];  r_w = w_rdata[11:8];  end
            default: begin r_act = act_rdata[15:12]; r_w = w_rdata[15:12]; end
        endcase
        case (rlane_q[1:0])
            2'd0:    r_p = p_rdata[31:0];
            2'd1:    r_p = p_rdata[63:32];
            2'd2:    r_p = p_rdata[95:64];
            default: r_p = '0;                             // p_rdata chi rong 96 bit
        endcase
        case (rlane_q)
            3'd0:    r_d = d_rdata[31:0];
            3'd1:    r_d = d_rdata[63:32];
            3'd2:    r_d = d_rdata[95:64];
            3'd3:    r_d = d_rdata[127:96];
            3'd4:    r_d = d_rdata[159:128];
            default: r_d = '0;
        endcase
        case (rsel_q)
            2'd0:    o_host_rdata = r_act;
            2'd1:    o_host_rdata = r_w;
            2'd2:    o_host_rdata = r_p;
            default: o_host_rdata = r_d;
        endcase
    end

    assign o_dbg_act_we    = act_we;
    assign o_dbg_act_waddr = act_waddr;
    assign o_dbg_act_wdata = act_wdata;
    assign o_dbg_act_wmask = act_wmask;

endmodule : npu_ctrl
