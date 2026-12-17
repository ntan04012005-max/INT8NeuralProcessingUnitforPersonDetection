// KHOI TINH TOAN npu_datapath -- khoi top cua Thanh vien A, hien thuc IF-1 ... IF-6
// By: Huynh Trung Kien
`timescale 1ns / 1ps

//   IF-3 beat --> win_shift --> mac_core --> epilogue --> ob_fifo --> IF-5 ket qua
//                 (OI-4,        (mang PE,    (requant    (bo dem
//                  che do B)     hang psum)   16 lan)     ngo ra)
//
// Bo cong theo Muc 3 tai lieu phan cong rev 1.3, CO 3 THAY DOI da chot:
//   - IF-1 them i_cfg_in_zp      : zero-point vao, cho duong tat bo nhan (OI-3)
//   - IF-3 bo i_bt_act_pe, thay bang i_bt_ncol + i_bt_act_col (OI-4): B chi gui
//     cac cot MOI cua cua so 3x3, thanh ghi cua so nam o day (win_shift.sv)
//         i_bt_ncol = 3 : diem anh dau dong ra (ox = 0) hoac dau tile cot moi
//         i_bt_ncol = s : cac diem anh sau, s = stride (1 hoac 2)
//         i_bt_act_col[j][kr][c] : cot moi j (0 = trai nhat), hang kernel kr, kenh c
//     o che do A hai cong nay khong dung (gia tri bat ky)
//   - IF-6 them o_pf_bypass      : tong so PE di duong tat (OI-3)
//
// CHONG MAT KET QUA BANG CREDIT. pend = so beat k_last da nhan ma ket qua chua
// duoc B lay khoi FIFO (= ket qua dang nam trong mac_core + epilogue + FIFO).
// o_bt_ready chi bat khi pend < OB_DEPTH, nen moi ket qua dang bay luon co san
// cho trong FIFO: FIFO khong bao gio day khi epilogue can ghi, va mang PE
// KHONG BAO GIO phai stall (i_stall cua mac_core noi 0). Day dung la cach
// "don gian" cua muc 5.6.1. Tu luc nhan beat toi luc B co the lay ket qua mat
// khoang 8 chu ky, nen OB_DEPTH >= 9 la du de chay 1 beat / chu ky khi
// i_ob_ready = 1 lien tuc; OB_DEPTH nho hon van DUNG, chi cham hon.
//
// o_bt_ready la THANH GHI (tinh tu pend cua chu ky sau), khong co duong to hop
// nao tu i_bt_valid hay i_ob_ready ra o_bt_ready (Muc 2.2, checklist 7.3).
// o_ob_valid / o_ob_data / o_ob_mask lay thang tu thanh ghi cua ob_fifo.
//
// Hop dong voi B (kiem tra bang assertion khi mo phong): i_cfg_load, i_wl_we,
// i_pl_we chi bat khi o_mac_idle = 1.

module npu_datapath
    import npu_if_pkg::*;
#(
    parameter bit PIPE_MUL  = 1'b1,
    parameter bit ZERO_GATE = 1'b1,
    parameter bit BYPASS    = 1'b1,     // OI-3: bat duong tat bo nhan
    parameter int OB_DEPTH  = 16,       // do sau FIFO ngo ra
    parameter int PF_W      = 32        // do rong bo dem hieu nang (IF-6)
) (
    // ---- 3.1 xung nhip va reset ----
    input  logic                              i_clk,
    input  logic                              i_reset,        // bat dong bo, muc cao

    // ---- IF-1 cau hinh lop ----
    input  logic                              i_cfg_load,     // xung: chot cac truong ben duoi
    input  logic                              i_cfg_mode_b,   // 0 = che do A, 1 = che do B
    input  logic [DW-1:0]                     i_cfg_in_zp,    // zero-point vao (OI-3)
    input  logic [DW-1:0]                     i_cfg_out_zp,
    input  logic [DW-1:0]                     i_cfg_act_min,
    input  logic [DW-1:0]                     i_cfg_act_max,

    // ---- IF-2 nap trong so ----
    input  logic                              i_wl_we,
    input  logic [RW-1:0]                     i_wl_row,
    input  logic [KW-1:0]                     i_wl_kslot,
    input  logic [COLS-1:0][DW-1:0]           i_wl_data,

    // ---- IF-3 dong beat ----
    input  logic                              i_bt_valid,
    output logic                              o_bt_ready,
    input  logic [ROWS-1:0]                   i_bt_row_en,
    input  logic [COLS-1:0]                   i_bt_col_en,
    input  logic [KW-1:0]                     i_bt_kslot,
    input  logic                              i_bt_k_first,
    input  logic                              i_bt_k_last,
    input  logic [ROWS-1:0][DW-1:0]           i_bt_act_row,   // che do A
    input  logic [1:0]                        i_bt_ncol,      // che do B (OI-4)
    input  logic [2:0][2:0][COLS-1:0][DW-1:0] i_bt_act_col,   // che do B (OI-4)

    // ---- IF-4 tham so requantization ----
    input  logic                              i_pl_we,
    input  logic [$clog2(COLS)-1:0]           i_pl_lane,
    input  logic [PSUM_W-1:0]                 i_pl_bias,
    input  logic [M0_W-1:0]                   i_pl_m0,
    input  logic [SH_W-1:0]                   i_pl_shift,

    // ---- IF-5 ket qua INT8 ----
    output logic                              o_ob_valid,
    input  logic                              i_ob_ready,
    output logic [COLS-1:0][DW-1:0]           o_ob_data,
    output logic [COLS-1:0]                   o_ob_mask,

    // ---- IF-6 trang thai va bo dem hieu nang ----
    output logic                              o_mac_idle,
    input  logic                              i_pf_clr,
    output logic [PF_W-1:0]                   o_pf_beats,     // so beat da nhan
    output logic [PF_W-1:0]                   o_pf_active,    // tong so PE thuc su nhan
    output logic [PF_W-1:0]                   o_pf_stall,     // chu ky i_bt_valid = 1, o_bt_ready = 0
    output logic [PF_W-1:0]                   o_pf_bypass     // tong so PE di duong tat (OI-3)
);

    localparam int LAT   = 2 + PIPE_MUL;                   // do tre pe_array
    localparam int CW    = $clog2(ROWS*COLS + 1);          // 9 bit
    localparam int PND_W = $clog2(OB_DEPTH + 1);
    localparam int CC_W  = $clog2(LAT + 2) + 1;            // dem beat trong mac_core
    localparam logic [PND_W-1:0] OB_FULL = OB_DEPTH;        // OB_DEPTH theo do rong cua pend

    initial begin
        if (OB_DEPTH < 1)
            $fatal(1, "npu_datapath: OB_DEPTH phai >= 1");
    end

    // ---------------- IF-1: thanh ghi cau hinh ----------------
    logic          cfg_mode_b;
    logic [DW-1:0] cfg_in_zp, cfg_out_zp, cfg_act_min, cfg_act_max;

    always_ff @(posedge i_clk or posedge i_reset) begin
        if (i_reset) begin
            cfg_mode_b  <= 1'b0;
            cfg_in_zp   <= '0;
            cfg_out_zp  <= '0;
            cfg_act_min <= 8'h80;           // -128
            cfg_act_max <= 8'h7f;           //  127
        end else if (i_cfg_load) begin
            cfg_mode_b  <= i_cfg_mode_b;
            cfg_in_zp   <= i_cfg_in_zp;
            cfg_out_zp  <= i_cfg_out_zp;
            cfg_act_min <= i_cfg_act_min;
            cfg_act_max <= i_cfg_act_max;
        end
    end

    // ---------------- IF-3: nhan beat ----------------
    logic bt_ready_q, accept;
    assign o_bt_ready = bt_ready_q;
    assign accept     = i_bt_valid & bt_ready_q;

    // ---------------- thanh ghi cua so 3x3 (OI-4) ----------------
    logic [ROWS-1:0][COLS-1:0][DW-1:0] act_pe;

    win_shift u_win (
        .i_clk     (i_clk),
        .i_reset   (i_reset),
        .i_accept  (accept),
        .i_mode_b  (cfg_mode_b),
        .i_ncol    (i_bt_ncol),
        .i_act_col (i_bt_act_col),
        .o_act_pe  (act_pe)
    );

    // ---------------- loi MAC ----------------
    logic [COLS-1:0][PSUM_W-1:0] psum;
    logic                        psum_upd, psum_valid;
    logic [COLS-1:0]             psum_mask;
    logic [CW-1:0]               active_cnt, byp_cnt;

    mac_core #(.PIPE_MUL(PIPE_MUL), .ZERO_GATE(ZERO_GATE), .BYPASS(BYPASS)) u_core (
        .i_clk        (i_clk),
        .i_reset      (i_reset),
        .i_stall      (1'b0),               // credit dam bao khong bao gio can stall
        .i_w_we       (i_wl_we),
        .i_w_row      (i_wl_row),
        .i_w_addr     (i_wl_kslot),
        .i_w_data     (i_wl_data),
        .i_in_valid   (accept),
        .i_mode_b     (cfg_mode_b),
        .i_row_en     (i_bt_row_en),
        .i_col_en     (i_bt_col_en),
        .i_kidx       (i_bt_kslot),
        .i_k_first    (i_bt_k_first),
        .i_k_last     (i_bt_k_last),
        .i_act_row    (i_bt_act_row),
        .i_act_pe     (act_pe),
        .i_in_zp      (cfg_in_zp),
        .o_psum       (psum),
        .o_psum_upd   (psum_upd),
        .o_psum_valid (psum_valid),
        .o_psum_mask  (psum_mask),
        .o_active_cnt (active_cnt),
        .o_byp_cnt    (byp_cnt)
    );

    // ---------------- epilogue ----------------
    logic                    epi_ready, epi_valid, fifo_ready;
    logic [COLS-1:0][DW-1:0] epi_data;
    logic [COLS-1:0]         epi_mask;

    epilogue u_epi (
        .i_clk      (i_clk),
        .i_reset    (i_reset),
        .i_valid    (psum_valid),
        .o_ready    (epi_ready),
        .i_acc      (psum),
        .i_mask     (psum_mask),
        .i_pl_we    (i_pl_we),
        .i_pl_lane  (i_pl_lane),
        .i_pl_bias  (i_pl_bias),
        .i_pl_m0    (i_pl_m0),
        .i_pl_shift (i_pl_shift),
        .i_out_zp   (cfg_out_zp),
        .i_act_min  (cfg_act_min),
        .i_act_max  (cfg_act_max),
        .o_valid    (epi_valid),
        .i_ready    (fifo_ready),
        .o_data     (epi_data),
        .o_mask     (epi_mask)
    );

    // ---------------- bo dem ngo ra ----------------
    localparam int OBW = COLS + COLS*DW;    // {mask, data} = 144 bit
    logic [PND_W-1:0] fifo_count_unused;

    ob_fifo #(.W(OBW), .DEPTH(OB_DEPTH)) u_ob (
        .i_clk   (i_clk),
        .i_reset (i_reset),
        .i_valid (epi_valid),
        .o_ready (fifo_ready),
        .i_data  ({epi_mask, epi_data}),
        .o_valid (o_ob_valid),
        .i_ready (i_ob_ready),
        .o_data  ({o_ob_mask, o_ob_data}),
        .o_count (fifo_count_unused)
    );

    // ---------------- credit va o_bt_ready ----------------
    logic [PND_W-1:0] pend, pend_next;
    logic             pop;

    assign pop       = o_ob_valid & i_ob_ready;
    assign pend_next = pend + {{(PND_W-1){1'b0}}, accept & i_bt_k_last} - {{(PND_W-1){1'b0}}, pop};

    always_ff @(posedge i_clk or posedge i_reset) begin
        if (i_reset) begin
            pend       <= '0;
            bt_ready_q <= 1'b0;             // len 1 o chu ky sau reset
        end else begin
            pend       <= pend_next;
            bt_ready_q <= (pend_next < OB_FULL);
        end
    end

    // ---------------- o_mac_idle ----------------
    // core_cnt: beat da nhan ma chua toi hang psum (moi beat cho dung mot o_psum_upd)
    logic [CC_W-1:0] core_cnt;

    always_ff @(posedge i_clk or posedge i_reset) begin
        if (i_reset)
            core_cnt <= '0;
        else
            core_cnt <= core_cnt + {{(CC_W-1){1'b0}}, accept} - {{(CC_W-1){1'b0}}, psum_upd};
    end

    // pend = 0 nghia la epilogue va FIFO deu rong (moi ket qua trong do deu dang "no")
    assign o_mac_idle = (core_cnt == '0) && (pend == '0);

    // ---------------- IF-6: bo dem hieu nang ----------------
    always_ff @(posedge i_clk or posedge i_reset) begin
        if (i_reset) begin
            o_pf_beats  <= '0;
            o_pf_active <= '0;
            o_pf_stall  <= '0;
            o_pf_bypass <= '0;
        end else if (i_pf_clr) begin
            o_pf_beats  <= '0;
            o_pf_active <= '0;
            o_pf_stall  <= '0;
            o_pf_bypass <= '0;
        end else begin
            if (accept)
                o_pf_beats <= o_pf_beats + 1'b1;
            if (i_bt_valid && !bt_ready_q)
                o_pf_stall <= o_pf_stall + 1'b1;
            if (psum_upd) begin
                o_pf_active <= o_pf_active + {{(PF_W-CW){1'b0}}, active_cnt};
                o_pf_bypass <= o_pf_bypass + {{(PF_W-CW){1'b0}}, byp_cnt};
            end
        end
    end

    // ---------------- kiem tra hop dong khi mo phong ----------------
    // synthesis translate_off
    always @(posedge i_clk) begin
        if (!i_reset) begin
            if (psum_valid && !epi_ready)
                $error("npu_datapath: MAT KET QUA -- epilogue ban khi mac_core dua psum (loi credit)");
            if (epi_valid && !fifo_ready)
                $error("npu_datapath: FIFO day khi epilogue can ghi (loi credit)");
            if (pend > OB_FULL)
                $error("npu_datapath: pend = %0d vuot OB_DEPTH = %0d", pend, OB_DEPTH);
            if (i_cfg_load && !o_mac_idle)
                $error("npu_datapath: IF-1 -- B nap cau hinh khi o_mac_idle = 0");
            if (i_wl_we && !o_mac_idle)
                $error("npu_datapath: IF-2 -- B ghi trong so khi o_mac_idle = 0");
            if (i_pl_we && !o_mac_idle)
                $error("npu_datapath: IF-4 -- B nap tham so khi o_mac_idle = 0");
            if (accept && cfg_mode_b && (i_bt_ncol == 2'd0))
                $error("npu_datapath: IF-3 -- che do B nhung i_bt_ncol = 0");
            if (accept && cfg_mode_b && (i_bt_kslot != '0 || !i_bt_k_first || !i_bt_k_last))
                $error("npu_datapath: IF-3 -- che do B moi diem anh phai la mot beat kslot 0, k_first = k_last = 1");
        end
    end
    // synthesis translate_on

endmodule : npu_datapath
