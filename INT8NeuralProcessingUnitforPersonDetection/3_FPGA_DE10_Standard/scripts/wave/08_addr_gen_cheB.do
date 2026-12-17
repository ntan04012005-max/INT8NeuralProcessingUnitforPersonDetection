onerror {resume}
configure wave -namecolwidth 240 -valuecolwidth 80 -timelineunits ns -signalnamewidth 1

add wave -noupdate {/tb_addr_gen/clk}
add wave -noupdate {/tb_addr_gen/start}
add wave -noupdate -radix unsigned -label {addr_gen trang thai} {/tb_addr_gen/dut/st}
add wave -noupdate -label {doc SRAM} {/tb_addr_gen/s_re}
add wave -noupdate -label {ghi line buffer} {/tb_addr_gen/lb_we}
add wave -noupdate -radix unsigned -label {bank ghi} {/tb_addr_gen/lb_wbank}
add wave -noupdate -label {doc line buffer} {/tb_addr_gen/lb_re}
add wave -noupdate {/tb_addr_gen/bt_valid}
add wave -noupdate {/tb_addr_gen/bt_ready}
add wave -noupdate -radix unsigned -label {ncol} {/tb_addr_gen/bt_nc}
add wave -noupdate -radix decimal -label {act_col[0][1][0]} {/tb_addr_gen/bt_ac[0][1][0]}
add wave -noupdate -radix decimal -label {act_col[1][1][0]} {/tb_addr_gen/bt_ac[1][1][0]}
add wave -noupdate -radix decimal -label {act_col[2][1][0]} {/tb_addr_gen/bt_ac[2][1][0]}
run 409500ns
view -undock wave
wave zoom range 407830ns 408700ns
