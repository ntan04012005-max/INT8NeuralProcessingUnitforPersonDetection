library verilog;
use verilog.vl_types.all;
entity win_shift is
    port(
        i_clk           : in     vl_logic;
        i_reset         : in     vl_logic;
        i_accept        : in     vl_logic;
        i_mode_b        : in     vl_logic;
        i_ncol          : in     vl_logic_vector(1 downto 0);
        i_act_col       : in     vl_logic_vector(2 downto 0);
        o_act_pe        : out    vl_logic_vector(15 downto 0)
    );
end win_shift;
