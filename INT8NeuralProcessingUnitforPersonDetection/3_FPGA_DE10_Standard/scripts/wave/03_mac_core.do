onerror {resume}
configure wave -namecolwidth 240 -valuecolwidth 80 -timelineunits ns -signalnamewidth 1

add wave -noupdate {/tb_mac_core/clk}
add wave -noupdate {/tb_mac_core/stall}
add wave -noupdate {/tb_mac_core/in_valid}
add wave -noupdate {/tb_mac_core/mode_b}
add wave -noupdate {/tb_mac_core/k_first}
add wave -noupdate {/tb_mac_core/k_last}
add wave -noupdate -radix unsigned {/tb_mac_core/kidx}
add wave -noupdate -radix hexadecimal {/tb_mac_core/row_en}
add wave -noupdate -radix decimal -label {act_row[0] (vao act_dist)} {/tb_mac_core/act_row[0]}
add wave -noupdate -radix decimal -label {act_dist ra: act[0][0]} {/tb_mac_core/dut/act[0][0]}
add wave -noupdate -radix decimal -label {act_dist ra: act[0][7]} {/tb_mac_core/dut/act[0][7]}
add wave -noupdate {/tb_mac_core/psum_upd}
add wave -noupdate {/tb_mac_core/psum_valid}
add wave -noupdate -radix decimal -label {psum[0]} {/tb_mac_core/psum[0]}
add wave -noupdate -radix decimal -label {psum[7]} {/tb_mac_core/psum[7]}
add wave -noupdate -radix unsigned {/tb_mac_core/active_cnt}
run 1500ns
view -undock wave
wave zoom range 725ns 985ns
