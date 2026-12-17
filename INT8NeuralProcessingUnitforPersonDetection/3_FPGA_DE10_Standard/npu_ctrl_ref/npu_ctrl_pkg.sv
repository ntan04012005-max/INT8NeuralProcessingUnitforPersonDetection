// npu_ctrl_pkg.sv -- descriptor va cac ham suy ra cua phia B (ban tham chieu)
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Descriptor 140 bit theo Bang 18 tai lieu phan cong, them kind = 3 (average
// pool, dong OI-6). Dong goi vao 5 tu 32 bit: bit 0 cua desc la bit 0 cua tu 0.
// Script npu_top/gen_npu_images.py dung DUNG thu tu truong nay (tu LSB len).

package npu_ctrl_pkg;

    localparam logic [1:0] K_CONV = 2'd0;   // conv thuong (im2col, che do A)
    localparam logic [1:0] K_DW   = 2'd1;   // depthwise 3x3 (che do B)
    localparam logic [1:0] K_PW   = 2'd2;   // pointwise 1x1, FC (che do A)
    localparam logic [1:0] K_POOL = 2'd3;   // average pool (khoi pool cua B)

    localparam int AW_ACT = 12;             // Activation SRAM: 4096 tu x 16 byte = 64 KiB
    localparam int AW_W   = 14;             // Weight SRAM: 16384 tu x 16 byte
    localparam int AW_P   = 12;             // Param SRAM: 4096 muc
    localparam int LB_AW  = 6;              // line buffer: 48 tu moi bank

    typedef struct packed {
        logic [11:0] p_base;        // [139:128] muc dau tien trong Param SRAM
        logic [13:0] w_base;        // [127:114] tu dau tien trong Weight SRAM
        logic [15:0] act_out_base;  // [113:98]  dia chi byte ngo ra (chia het cho 16)
        logic [15:0] act_in_base;   // [97:82]   dia chi byte ngo vao (chia het cho 16)
        logic [7:0]  act_max;       // [81:74]
        logic [7:0]  act_min;       // [73:66]
        logic [7:0]  out_zp;        // [65:58]
        logic [7:0]  in_zp;         // [57:50]
        logic [8:0]  c_out;         // [49:41]
        logic [8:0]  c_in;          // [40:32]
        logic [7:0]  w_in;          // [31:24]
        logic [7:0]  h_in;          // [23:16]
        logic [1:0]  pad_r;         // [15:14]
        logic [1:0]  pad_l;         // [13:12]
        logic [1:0]  pad_b;         // [11:10]
        logic [1:0]  pad_t;         // [9:8]
        logic [1:0]  stride;        // [7:6]
        logic [1:0]  s;             // [5:4]   so cot kernel (1 hoac 3)
        logic [1:0]  r;             // [3:2]   so hang kernel
        logic [1:0]  kind;          // [1:0]
    } desc_t;

    // ---- cac dai luong suy ra tu descriptor ----
    // [BAN KIT] chia cho stride (1..3) khong dung bo chia tong quat (bo chia la duong cham nhat ~48 ns):
    // stride 2 = dich 1 bit; stride 3: x / 3 = (x * 171) >> 9, dung voi moi 0 <= x <= 511
    function automatic int div_stride(int x, logic [1:0] st);
        case (st)
            2'd2:    return x >>> 1;
            2'd3:    return (x * 171) >>> 9;
            default: return x;                       // stride 1 (0 khong hop le)
        endcase
    endfunction

    function automatic int f_h_out(desc_t d);
        return div_stride(int'(d.h_in) + d.pad_t + d.pad_b - d.r, d.stride) + 1;
    endfunction

    function automatic int f_w_out(desc_t d);
        return div_stride(int'(d.w_in) + d.pad_l + d.pad_r - d.s, d.stride) + 1;
    endfunction

    function automatic int f_k_len(desc_t d);           // so phan tu tong tich
        return (d.kind == K_DW) ? d.r * d.s : d.r * d.s * int'(d.c_in);
    endfunction

    function automatic int f_k_tiles(desc_t d);
        return (f_k_len(d) + 15) / 16;
    endfunction

    function automatic int f_n_col(desc_t d);           // so kenh ra theo cot PE
        return (d.kind == K_DW) ? int'(d.c_in) : int'(d.c_out);
    endfunction

    function automatic int f_c_tiles(desc_t d);
        return (f_n_col(d) + 15) / 16;
    endfunction

    function automatic logic [15:0] f_col_en(desc_t d, int ct);   // c < min(16, N - ct*16)
        int v;
        v = f_n_col(d) - ct * 16;
        if (v >= 16) return 16'hFFFF;
        return (16'h1 << v) - 16'h1;
    endfunction

endpackage : npu_ctrl_pkg
