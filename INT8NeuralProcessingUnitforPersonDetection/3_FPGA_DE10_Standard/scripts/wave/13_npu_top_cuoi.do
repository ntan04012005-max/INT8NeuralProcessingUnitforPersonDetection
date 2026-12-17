onerror {resume}
# $finish cua testbench lam GUI dung macro -> tiep tuc de con phong song
onbreak {resume}
configure wave -namecolwidth 240 -valuecolwidth 80 -timelineunits ns -signalnamewidth 1

add wave -noupdate {/tb_npu_top/clk}
add wave -noupdate {/tb_npu_top/busy}
add wave -noupdate {/tb_npu_top/done}
add wave -noupdate -radix unsigned -label {lop dang chay} {/tb_npu_top/layer}
add wave -noupdate -radix unsigned -label {layer_ctrl trang thai} {/tb_npu_top/dut/u_ctrl/u_lc/st}
add wave -noupdate -label {IF-3 bt_valid} {/tb_npu_top/dut/bt_valid}
add wave -noupdate -label {IF-5 ob_valid} {/tb_npu_top/dut/ob_valid}
add wave -noupdate -radix hexadecimal -label {ob_mask} {/tb_npu_top/dut/ob_mask}
add wave -noupdate -radix decimal -label {FC logit 0 (khong nguoi)} {/tb_npu_top/dut/ob_data[0]}
add wave -noupdate -radix decimal -label {FC logit 1 (co nguoi)} {/tb_npu_top/dut/ob_data[1]}
add wave -noupdate -label {host doc} {/tb_npu_top/h_re}
add wave -noupdate -radix hexadecimal -label {host doc duoc} {/tb_npu_top/h_rdata}
run -all
view -undock wave
wave zoom range 2081380ns 2081600ns
