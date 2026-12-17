// npu_if_pkg.sv -- Tham so dung chung giua Thanh vien A (npu_datapath)
//                   va Thanh vien B (npu_ctrl), de tai U01
`timescale 1ns / 1ps

// Theo Bang 2, Muc 2.2.2 tai lieu "Phan cong cong viec va dac ta giao dien U01".
// Thu muc common/ la tai san CHUNG: moi thay doi phai co nguoi kia dong y.

package npu_if_pkg;

    parameter int ROWS     = 16;  // so hang mang PE
    parameter int COLS     = 16;  // so cot mang PE
    parameter int DW       = 8;   // do rong activation, trong so, ket qua (INT8)
    parameter int KT_DEPTH = 16;  // so K-slot moi PE -> gioi han K <= ROWS * KT_DEPTH = 256
    parameter int KW       = 4;   // do rong chi so K-slot
    parameter int RW       = 4;   // do rong chi so hang
    parameter int PSUM_W   = 32;  // do rong hang psum va bias
    parameter int M0_W     = 32;  // he so M0 (Q0.31, khong am)
    parameter int SH_W     = 5;   // so bit dich phai n, n trong [0, 31]

endpackage : npu_if_pkg
