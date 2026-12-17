onerror {resume}
configure wave -namecolwidth 240 -valuecolwidth 80 -timelineunits ns -signalnamewidth 1

add wave -noupdate {/tb_mac_unit/clk}
add wave -noupdate {/tb_mac_unit/reset}
add wave -noupdate {/tb_mac_unit/stall}
add wave -noupdate {/tb_mac_unit/w_we}
add wave -noupdate -radix unsigned {/tb_mac_unit/w_addr}
add wave -noupdate -radix decimal {/tb_mac_unit/w_data}
add wave -noupdate {/tb_mac_unit/in_en}
add wave -noupdate -radix decimal {/tb_mac_unit/act_in}
add wave -noupdate -radix unsigned {/tb_mac_unit/kidx}
add wave -noupdate -radix decimal {/tb_mac_unit/prod_out}
add wave -noupdate {/tb_mac_unit/gated_out}
run 3600ns
view -undock wave
wave zoom range 3255ns 3555ns
