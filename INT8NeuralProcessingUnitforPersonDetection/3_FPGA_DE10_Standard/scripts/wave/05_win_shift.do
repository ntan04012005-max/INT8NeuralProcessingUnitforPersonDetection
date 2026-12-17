onerror {resume}
configure wave -namecolwidth 240 -valuecolwidth 80 -timelineunits ns -signalnamewidth 1

add wave -noupdate {/tb_win_shift/clk}
add wave -noupdate {/tb_win_shift/accept}
add wave -noupdate {/tb_win_shift/mode_b}
add wave -noupdate -radix unsigned {/tb_win_shift/ncol}
add wave -noupdate -radix decimal -label {act_col[0][1][0]} {/tb_win_shift/act_col[0][1][0]}
add wave -noupdate -radix decimal -label {act_col[1][1][0]} {/tb_win_shift/act_col[1][1][0]}
add wave -noupdate -radix decimal -label {act_col[2][1][0]} {/tb_win_shift/act_col[2][1][0]}
add wave -noupdate -radix decimal -label {act_pe tap3 kenh0} {/tb_win_shift/act_pe[3][0]}
add wave -noupdate -radix decimal -label {act_pe tap4 kenh0} {/tb_win_shift/act_pe[4][0]}
add wave -noupdate -radix decimal -label {act_pe tap5 kenh0} {/tb_win_shift/act_pe[5][0]}
run 400ns
view -undock wave
wave zoom range 25ns 165ns
