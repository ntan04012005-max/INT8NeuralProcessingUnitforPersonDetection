onerror {resume}
configure wave -namecolwidth 240 -valuecolwidth 80 -timelineunits ns -signalnamewidth 1

add wave -noupdate {/tb_npu_top/clk}
add wave -noupdate {/tb_npu_top/busy}
add wave -noupdate -radix unsigned -label {lop dang chay} {/tb_npu_top/layer}
add wave -noupdate -radix unsigned -label {layer_ctrl trang thai} {/tb_npu_top/dut/u_ctrl/u_lc/st}
add wave -noupdate -label {IF-1 cfg_load} {/tb_npu_top/dut/cfg_load}
add wave -noupdate -label {IF-2 wl_we} {/tb_npu_top/dut/wl_we}
add wave -noupdate -label {IF-4 pl_we} {/tb_npu_top/dut/pl_we}
add wave -noupdate -label {IF-3 bt_valid} {/tb_npu_top/dut/bt_valid}
add wave -noupdate -label {IF-3 bt_ready} {/tb_npu_top/dut/bt_ready}
add wave -noupdate -label {IF-5 ob_valid} {/tb_npu_top/dut/ob_valid}
add wave -noupdate -label {ghi Activation SRAM} {/tb_npu_top/dut/u_ctrl/act_we}
add wave -noupdate -label {IF-6 mac_idle} {/tb_npu_top/dut/mac_idle}
run 707000ns
view -undock wave
wave zoom range 705950ns 706700ns
