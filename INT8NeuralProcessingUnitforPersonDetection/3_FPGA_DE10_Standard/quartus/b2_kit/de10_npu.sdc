# Kit DE10-Standard: CLOCK_50 vao PLL, NPU chay o xung PLL 25 MHz
create_clock -name CLOCK_50 -period 20.000 [get_ports CLOCK_50]
derive_pll_clocks
derive_clock_uncertainty
# xung JTAG cua USB-Blaster (khoi JTAG-to-Avalon), khong dong bo voi xung NPU
create_clock -name altera_reserved_tck -period 33.333 [get_ports altera_reserved_tck]
set_clock_groups -asynchronous -group [get_clocks altera_reserved_tck]
# nut bam, LED: tin hieu cham, khong rang buoc
set_false_path -from [get_ports {KEY[*]}]
set_false_path -to [get_ports {LEDR[*]}]
set_false_path -to [get_ports {HEX*}]
