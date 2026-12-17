onerror {resume}
configure wave -namecolwidth 240 -valuecolwidth 80 -timelineunits ns -signalnamewidth 1

add wave -noupdate {/tb_npu_datapath/clk}
add wave -noupdate {/tb_npu_datapath/wl_we}
add wave -noupdate {/tb_npu_datapath/bt_valid}
add wave -noupdate {/tb_npu_datapath/bt_ready}
add wave -noupdate -radix unsigned {/tb_npu_datapath/bt_ncol}
add wave -noupdate {/tb_npu_datapath/bt_k_last}
add wave -noupdate {/tb_npu_datapath/ob_valid}
add wave -noupdate -label {ob_ready (B nhan)} {/tb_npu_datapath/ob_ready}
add wave -noupdate -radix decimal -label {ob_data[0]} {/tb_npu_datapath/ob_data[0]}
add wave -noupdate -radix decimal -label {ob_data[1]} {/tb_npu_datapath/ob_data[1]}
add wave -noupdate -radix hexadecimal {/tb_npu_datapath/ob_mask}
add wave -noupdate -radix unsigned -label {ob_fifo: so phan tu} {/tb_npu_datapath/dut/u_ob/o_count}
add wave -noupdate {/tb_npu_datapath/mac_idle}
add wave -noupdate -radix unsigned {/tb_npu_datapath/pf_beats}
run 2600ns
view -undock wave
wave zoom range 315ns 775ns
