onerror {resume}
configure wave -namecolwidth 240 -valuecolwidth 80 -timelineunits ns -signalnamewidth 1

add wave -noupdate {/tb_addr_gen/clk}
add wave -noupdate {/tb_addr_gen/start}
add wave -noupdate -radix unsigned -label {addr_gen trang thai} {/tb_addr_gen/dut/st}
add wave -noupdate -label {doc SRAM} {/tb_addr_gen/s_re}
add wave -noupdate -radix unsigned -label {dia chi tu SRAM} {/tb_addr_gen/s_raddr}
add wave -noupdate -radix decimal -label {frontier} {/tb_addr_gen/dut/frontier}
add wave -noupdate {/tb_addr_gen/bt_valid}
add wave -noupdate {/tb_addr_gen/bt_ready}
add wave -noupdate -radix unsigned -label {kslot} {/tb_addr_gen/bt_ks}
add wave -noupdate -radix hexadecimal -label {row_en} {/tb_addr_gen/bt_re}
add wave -noupdate -radix decimal -label {act_row[0]} {/tb_addr_gen/bt_ar[0]}
add wave -noupdate -radix decimal -label {act_row[1]} {/tb_addr_gen/bt_ar[1]}
add wave -noupdate -radix decimal -label {act_row[2]} {/tb_addr_gen/bt_ar[2]}
add wave -noupdate -radix decimal -label {act_row[3]} {/tb_addr_gen/bt_ar[3]}
run 35000ns
view -undock wave
wave zoom range 34590ns 34800ns
