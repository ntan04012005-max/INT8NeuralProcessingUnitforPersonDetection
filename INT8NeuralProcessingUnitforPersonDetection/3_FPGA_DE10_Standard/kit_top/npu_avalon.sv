// npu_avalon.sv -- vo boc npu_top cho kit DE10-Standard: cong Avalon-MM cho PC (qua JTAG), thanh ghi
//                  dieu khien, bo dem chu ky, checksum moi byte NPU ghi, chot 2 logit.
// By: Huynh Trung Kien
`timescale 1ns / 1ps

// Ban do dia chi (dia chi BYTE 23 bit tu bridge cua Platform Designer, tu 32 bit):
//   addr[22] = 0 : cua so 4 SRAM cua NPU = dung cong host cua npu_top
//                  sel = addr[21:20] (0 Act, 1 Weight, 2 Param, 3 Desc), tu 32 bit = addr[19:2]
//                  (giong het dong "H sel addr value" cua npu_images.txt)
//   addr[22] = 1 : thanh ghi, chi so addr[5:2]
//     0 ID        "NPU1" = 32'h4E505531                    (doc)
//     1 CTRL      ghi: bit0 = start (xung), bit[12:8] = so lop; doc: so lop
//     2 STATUS    bit0 busy, bit1 done (giu den lan start sau), bit[12:8] lop dang chay
//     3 CYCLES    so chu ky tu start den done
//     4 CHK_SUM   tong u8(gia tri) * ((dia chi byte mod 16) + 1) cua MOI byte NPU ghi Activation SRAM
//     5 CHK_ADDR  tong dia chi byte (16 bit) cua cac byte do
//     6 NBYTES    so byte NPU da ghi
//     7 LOGITS    {16'h0, logit1, logit0} (byte cua lop cuoi, lan 0 va 1)
//     8..11       pf_beats, pf_active, pf_stall, pf_bypass (bo dem hieu nang cua A)
// Doc tre 1 chu ky (readdatavalid), khong waitrequest. Ghi cua so SRAM bi bo qua khi NPU busy
// (npu_ctrl tu chan), giong testbench.
// CHK_SUM / CHK_ADDR / NBYTES khong phu thuoc thu tu ghi nen tinh truoc duoc tu dap an TFLite
// (kit_top/kit_checksum.py): trung ca 3 => moi byte ra cua moi lop deu dung.

module npu_avalon #(
    parameter int N_LAYERS_DEFAULT = 29
) (
    input  logic        clk,
    input  logic        reset,
    input  logic [22:0] avs_address,
    input  logic        avs_read,
    input  logic        avs_write,
    input  logic [31:0] avs_writedata,
    output logic [31:0] avs_readdata,
    output logic        avs_readdatavalid,
    output logic        avs_waitrequest,
    input  logic        key_start,          // xung: chay lai voi du lieu dang co trong SRAM
    output logic        o_busy,
    output logic        o_done,
    output logic        o_person,
    output logic [7:0]  o_logit0,
    output logic [7:0]  o_logit1,
    output logic [31:0] o_cycles
);

    // ---------------- NPU ----------------
    logic        h_we, h_re, start, npu_done, npu_busy;
    logic [4:0]  n_layers, layer;
    logic [31:0] h_rdata, pf_beats, pf_active, pf_stall, pf_bypass;
    logic        dbg_we;
    logic [11:0] dbg_waddr;
    logic [127:0] dbg_wdata;
    logic [15:0] dbg_wmask;

    assign h_we = avs_write && !avs_address[22];
    assign h_re = avs_read  && !avs_address[22];

    npu_top u_npu (
        .i_clk(clk), .i_reset(reset),
        .i_host_we(h_we), .i_host_re(h_re), .i_host_sel(avs_address[21:20]), .i_host_addr(avs_address[19:2]),
        .i_host_wdata(avs_writedata), .o_host_rdata(h_rdata),
        .i_start(start), .i_n_layers(n_layers), .o_done(npu_done), .o_busy(npu_busy), .o_layer(layer),
        .o_pf_beats(pf_beats), .o_pf_active(pf_active), .o_pf_stall(pf_stall), .o_pf_bypass(pf_bypass),
        .o_dbg_act_we(dbg_we), .o_dbg_act_waddr(dbg_waddr), .o_dbg_act_wdata(dbg_wdata),
        .o_dbg_act_wmask(dbg_wmask)
    );

    // ---------------- dieu khien ----------------
    logic        reg_wr, ctrl_wr;
    logic        done_q;
    logic [31:0] cycles;
    assign reg_wr  = avs_write && avs_address[22];
    assign ctrl_wr = reg_wr && (avs_address[5:2] == 4'd1);
    assign start   = !npu_busy && ((ctrl_wr && avs_writedata[0]) || key_start);

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            n_layers <= 5'(N_LAYERS_DEFAULT); done_q <= 1'b0; cycles <= '0;
        end else begin
            if (ctrl_wr && avs_writedata[12:8] != '0) n_layers <= avs_writedata[12:8];
            if (start)         begin done_q <= 1'b0; cycles <= '0; end
            else if (npu_busy) cycles <= cycles + 32'd1;
            if (npu_done)      done_q <= 1'b1;
        end
    end

    // ---------------- checksum (1 tang thanh ghi roi cong) ----------------
    logic         c_we;
    logic [11:0]  c_addr;
    logic [15:0][7:0] c_dat;
    logic [15:0]  c_msk;
    logic [4:0]   c_layer;
    logic [19:0]  w_sum;
    logic [4:0]   w_cnt;
    logic [7:0]   w_jsum;
    always_comb begin
        w_sum = '0; w_cnt = '0; w_jsum = '0;
        for (int j = 0; j < 16; j++)
            if (c_msk[j]) begin
                w_sum  = w_sum + 20'(c_dat[j]) * 20'(j + 1);
                w_cnt  = w_cnt + 5'd1;
                w_jsum = w_jsum + 8'(j);
            end
    end

    logic [31:0] chk_sum, chk_addr, nbytes;
    logic [7:0]  logit0, logit1;
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            c_we <= 1'b0; c_addr <= '0; c_dat <= '0; c_msk <= '0; c_layer <= '0;
            chk_sum <= '0; chk_addr <= '0; nbytes <= '0; logit0 <= '0; logit1 <= '0;
        end else begin
            c_we <= dbg_we && npu_busy; c_addr <= dbg_waddr; c_dat <= dbg_wdata; c_msk <= dbg_wmask;
            c_layer <= layer;
            if (start) begin
                chk_sum <= '0; chk_addr <= '0; nbytes <= '0;
            end else if (c_we) begin
                chk_sum  <= chk_sum  + 32'(w_sum);
                chk_addr <= chk_addr + 32'(w_cnt) * {16'd0, c_addr, 4'd0} + 32'(w_jsum);
                nbytes   <= nbytes   + 32'(w_cnt);
                if (c_layer == n_layers - 5'd1) begin          // lop cuoi (FC): 2 logit o lan 0, 1
                    if (c_msk[0]) logit0 <= c_dat[0];
                    if (c_msk[1]) logit1 <= c_dat[1];
                end
            end
        end
    end

    // ---------------- doc ----------------
    logic        rd_q, rd_reg_q;
    logic [31:0] reg_q;
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            rd_q <= 1'b0; rd_reg_q <= 1'b0; reg_q <= '0;
        end else begin
            rd_q <= avs_read; rd_reg_q <= avs_address[22];
            case (avs_address[5:2])
                4'd0:    reg_q <= 32'h4E505531;
                4'd1:    reg_q <= {19'd0, n_layers, 8'd0};
                4'd2:    reg_q <= {19'd0, layer, 6'd0, done_q, npu_busy};
                4'd3:    reg_q <= cycles;
                4'd4:    reg_q <= chk_sum;
                4'd5:    reg_q <= chk_addr;
                4'd6:    reg_q <= nbytes;
                4'd7:    reg_q <= {16'd0, logit1, logit0};
                4'd8:    reg_q <= pf_beats;
                4'd9:    reg_q <= pf_active;
                4'd10:   reg_q <= pf_stall;
                4'd11:   reg_q <= pf_bypass;
                default: reg_q <= '0;
            endcase
        end
    end
    assign avs_readdata      = rd_reg_q ? reg_q : h_rdata;
    assign avs_readdatavalid = rd_q;
    assign avs_waitrequest   = 1'b0;

    // ---------------- hien thi tren kit ----------------
    assign o_busy   = npu_busy;
    assign o_done   = done_q;
    assign o_logit0 = logit0;
    assign o_logit1 = logit1;
    assign o_person = done_q && ($signed(logit1) > $signed(logit0));
    assign o_cycles = cycles;

endmodule : npu_avalon
