onerror {resume}
configure wave -namecolwidth 240 -valuecolwidth 80 -timelineunits ns -signalnamewidth 1

add wave -noupdate {/tb_epilogue/clk}
add wave -noupdate {/tb_epilogue/in_valid}
add wave -noupdate -label {o_ready} {/tb_epilogue/in_ready}
add wave -noupdate -radix decimal -label {acc[0]} {/tb_epilogue/acc[0]}
add wave -noupdate -radix decimal -label {acc[1]} {/tb_epilogue/acc[1]}
add wave -noupdate -label {o_valid} {/tb_epilogue/out_valid}
add wave -noupdate -label {i_ready (B nhan)} {/tb_epilogue/out_ready}
add wave -noupdate -radix decimal -label {o_data[0]} {/tb_epilogue/out_data[0]}
add wave -noupdate -radix decimal -label {o_data[1]} {/tb_epilogue/out_data[1]}
add wave -noupdate -radix hexadecimal -label {o_mask} {/tb_epilogue/out_mask}
run 8400ns
view -undock wave
wave zoom range 7965ns 8265ns
