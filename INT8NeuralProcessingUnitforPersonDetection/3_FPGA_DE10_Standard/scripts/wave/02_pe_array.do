onerror {resume}
configure wave -namecolwidth 240 -valuecolwidth 80 -timelineunits ns -signalnamewidth 1

add wave -noupdate {/tb_pe_array/clk}
add wave -noupdate {/tb_pe_array/stall}
add wave -noupdate {/tb_pe_array/in_valid}
add wave -noupdate -radix hexadecimal {/tb_pe_array/row_en}
add wave -noupdate -radix hexadecimal {/tb_pe_array/col_en}
add wave -noupdate -radix unsigned {/tb_pe_array/kidx}
add wave -noupdate -radix decimal -label {act[0][0]} {/tb_pe_array/act[0][0]}
add wave -noupdate -radix decimal -label {act[15][15]} {/tb_pe_array/act[15][15]}
add wave -noupdate -radix decimal -label {col_sum[0]} {/tb_pe_array/col_sum[0]}
add wave -noupdate -radix decimal -label {col_sum[15]} {/tb_pe_array/col_sum[15]}
add wave -noupdate -radix unsigned {/tb_pe_array/active_cnt}
run 1100ns
view -undock wave
wave zoom range 705ns 815ns
