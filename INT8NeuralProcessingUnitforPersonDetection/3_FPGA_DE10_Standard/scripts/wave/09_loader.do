onerror {resume}
configure wave -namecolwidth 240 -valuecolwidth 80 -timelineunits ns -signalnamewidth 1

add wave -noupdate {/tb_loader/clk}
add wave -noupdate {/tb_loader/start}
add wave -noupdate -label {doc Weight SRAM} {/tb_loader/w_re}
add wave -noupdate -radix unsigned {/tb_loader/w_raddr}
add wave -noupdate -label {IF-2 wl_we} {/tb_loader/wl_we}
add wave -noupdate -radix unsigned {/tb_loader/wl_row}
add wave -noupdate -radix unsigned -label {wl_kslot} {/tb_loader/wl_ks}
add wave -noupdate -label {doc Param SRAM} {/tb_loader/p_re}
add wave -noupdate -label {IF-4 pl_we} {/tb_loader/pl_we}
add wave -noupdate -radix unsigned {/tb_loader/pl_lane}
add wave -noupdate -radix unsigned {/tb_loader/pl_shift}
add wave -noupdate {/tb_loader/done}
run 600ns
view -undock wave
wave zoom range 30ns 560ns
