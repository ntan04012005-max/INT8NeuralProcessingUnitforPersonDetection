onerror {resume}
configure wave -namecolwidth 240 -valuecolwidth 80 -timelineunits ns -signalnamewidth 1

add wave -noupdate {/tb_writeback/clk}
add wave -noupdate {/tb_writeback/start}
add wave -noupdate {/tb_writeback/ob_valid}
add wave -noupdate {/tb_writeback/ob_ready}
add wave -noupdate -radix hexadecimal {/tb_writeback/ob_mask}
add wave -noupdate -radix decimal -label {ob_data[0]} {/tb_writeback/ob_data[0]}
add wave -noupdate -label {ghi SRAM} {/tb_writeback/wb_we}
add wave -noupdate -radix unsigned -label {tu SRAM} {/tb_writeback/wb_waddr}
add wave -noupdate -radix hexadecimal -label {mat na byte} {/tb_writeback/wb_wmask}
add wave -noupdate -radix decimal -label {byte 0 ghi} {/tb_writeback/wb_wdata[0]}
add wave -noupdate -radix decimal -label {byte 8 ghi} {/tb_writeback/wb_wdata[8]}
run 41400ns
view -undock wave
wave zoom range 41000ns 41300ns
