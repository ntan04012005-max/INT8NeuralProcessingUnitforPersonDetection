# Loi NPU chay 25 MHz tren kit (nguoi dung chon 2026-11-20; duong cham nhat epilogue ~35 ns)
create_clock -name clk -period 40.000 [get_ports i_clk]
derive_clock_uncertainty
# chan la virtual pin: khong rang buoc I/O
set_false_path -from [all_inputs] -to [all_registers]
set_false_path -from [all_registers] -to [all_outputs]
