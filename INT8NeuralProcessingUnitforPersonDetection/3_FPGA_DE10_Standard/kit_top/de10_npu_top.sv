// de10_npu_top.sv -- top-level cho kit DE10-Standard: NPU INT8 (A + B) dieu khien tu PC qua cap USB-Blaster
// By: Huynh Trung Kien
`timescale 1ns / 1ps

//   CLOCK_50 -> PLL -> 25 MHz (NPU dat ~37 MHz o goc cham nhat; chay 25 MHz cho du bien)
//   PC (System Console) -> JTAG-to-Avalon Master (jtag_sys, Platform Designer) -> npu_avalon -> npu_top
//
//   KEY0    : reset (nhan = reset)
//   KEY1    : chay lai NPU voi du lieu dang co trong SRAM (khong can PC)
//   LEDR0   : done            LEDR1 : CO NGUOI (logit1 > logit0)       LEDR2 : NPU dang chay (busy)
//   LEDR9   : PLL da khoa
//   HEX5-4  : logit0 (khong nguoi), hex      HEX1-0 : logit1 (co nguoi), hex
//   HEX3-2  : "--" khi chua co ket qua, trong khi da xong

module de10_npu_top (
    input  logic       CLOCK_50,
    input  logic [3:0] KEY,
    output logic [9:0] LEDR,
    output logic [6:0] HEX0, HEX1, HEX2, HEX3, HEX4, HEX5
);

    // ---------------- PLL 50 -> 25 MHz ----------------
    logic clk, locked;
    altera_pll #(
        .fractional_vco_multiplier ("false"),
        .reference_clock_frequency ("50.0 MHz"),
        .operation_mode            ("direct"),
        .number_of_clocks          (1),
        .output_clock_frequency0   ("25.000000 MHz"),
        .phase_shift0              ("0 ps"),
        .duty_cycle0               (50),
        .pll_type                  ("General"),
        .pll_subtype               ("General")
    ) u_pll (
        .refclk (CLOCK_50),
        .rst    (1'b0),
        .outclk (clk),
        .locked (locked),
        .fboutclk (),
        .fbclk  (1'b0)
    );

    // ---------------- reset dong bo (KEY0 nhan = 0, hoac PLL chua khoa) ----------------
    logic [2:0] rst_sync;
    logic       reset;
    always_ff @(posedge clk or negedge locked) begin
        if (!locked) rst_sync <= 3'b111;
        else         rst_sync <= {rst_sync[1:0], ~KEY[0]};
    end
    assign reset = rst_sync[2];

    // ---------------- KEY1: xung start (dong bo, bat canh nhan) ----------------
    logic [2:0] k1;
    logic       key_start;
    always_ff @(posedge clk or posedge reset) begin
        if (reset) k1 <= 3'b111;
        else       k1 <= {k1[1:0], KEY[1]};
    end
    assign key_start = k1[2] & ~k1[1];               // 1 -> 0 (nut duoc nhan)

    // ---------------- he thong JTAG (Platform Designer) ----------------
    logic [22:0] av_address;
    logic        av_read, av_write, av_readdatavalid, av_waitrequest;
    logic [31:0] av_writedata, av_readdata;
    jtag_sys u_sys (
        .clk_clk           (clk),
        .reset_reset_n     (~reset),
        .npu_waitrequest   (av_waitrequest),
        .npu_readdata      (av_readdata),
        .npu_readdatavalid (av_readdatavalid),
        .npu_burstcount    (),
        .npu_writedata     (av_writedata),
        .npu_address       (av_address),
        .npu_write         (av_write),
        .npu_read          (av_read),
        .npu_byteenable    (),
        .npu_debugaccess   ()
    );

    // ---------------- NPU + thanh ghi ----------------
    logic        busy, done, person;
    logic [7:0]  logit0, logit1;
    npu_avalon u_npu (
        .clk(clk), .reset(reset),
        .avs_address(av_address), .avs_read(av_read), .avs_write(av_write), .avs_writedata(av_writedata),
        .avs_readdata(av_readdata), .avs_readdatavalid(av_readdatavalid), .avs_waitrequest(av_waitrequest),
        .key_start(key_start),
        .o_busy(busy), .o_done(done), .o_person(person), .o_logit0(logit0), .o_logit1(logit1), .o_cycles()
    );

    // ---------------- LED, LED 7 doan (tich cuc muc thap) ----------------
    function automatic logic [6:0] seg7(input logic [3:0] x);   // bit 0 = a ... bit 6 = g, 0 = sang
        case (x)
            4'h0: return 7'b1000000;  4'h1: return 7'b1111001;  4'h2: return 7'b0100100;  4'h3: return 7'b0110000;
            4'h4: return 7'b0011001;  4'h5: return 7'b0010010;  4'h6: return 7'b0000010;  4'h7: return 7'b1111000;
            4'h8: return 7'b0000000;  4'h9: return 7'b0010000;  4'hA: return 7'b0001000;  4'hB: return 7'b0000011;
            4'hC: return 7'b1000110;  4'hD: return 7'b0100001;  4'hE: return 7'b0000110;  default: return 7'b0001110;
        endcase
    endfunction
    localparam logic [6:0] SEG_OFF = 7'b1111111, SEG_DASH = 7'b0111111;

    always_ff @(posedge clk) begin
        LEDR <= {locked, 6'd0, busy, person, done};
        HEX5 <= done ? seg7(logit0[7:4]) : SEG_DASH;
        HEX4 <= done ? seg7(logit0[3:0]) : SEG_DASH;
        HEX3 <= done ? SEG_OFF : SEG_DASH;
        HEX2 <= done ? SEG_OFF : SEG_DASH;
        HEX1 <= done ? seg7(logit1[7:4]) : SEG_DASH;
        HEX0 <= done ? seg7(logit1[3:0]) : SEG_DASH;
    end

endmodule : de10_npu_top
