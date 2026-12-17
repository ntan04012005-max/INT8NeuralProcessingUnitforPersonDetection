onerror {resume}
configure wave -namecolwidth 240 -valuecolwidth 80 -timelineunits ns -signalnamewidth 1

add wave -noupdate {/tb_pool_unit/clk}
add wave -noupdate {/tb_pool_unit/start}
add wave -noupdate -label {doc SRAM} {/tb_pool_unit/p_re}
add wave -noupdate -radix unsigned {/tb_pool_unit/p_raddr}
add wave -noupdate -radix decimal -label {byte 0 doc ve} {/tb_pool_unit/rdata[0]}
add wave -noupdate -radix decimal -label {tong kenh 0 (acc)} {/tb_pool_unit/dut/acc[0]}
add wave -noupdate -label {ghi SRAM} {/tb_pool_unit/p_we}
add wave -noupdate -radix unsigned {/tb_pool_unit/p_waddr}
add wave -noupdate -radix decimal -label {ket qua kenh 0} {/tb_pool_unit/p_wdata[0]}
add wave -noupdate {/tb_pool_unit/done}
run 3300ns
view -undock wave
wave zoom range 2910ns 3200ns
