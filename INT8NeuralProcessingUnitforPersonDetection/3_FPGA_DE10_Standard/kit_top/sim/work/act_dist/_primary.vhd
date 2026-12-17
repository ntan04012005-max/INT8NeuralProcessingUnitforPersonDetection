library verilog;
use verilog.vl_types.all;
entity act_dist is
    port(
        i_mode_b        : in     vl_logic;
        i_act_row       : in     vl_logic_vector(15 downto 0);
        i_act_pe        : in     vl_logic_vector(15 downto 0);
        o_act           : out    vl_logic_vector(15 downto 0)
    );
end act_dist;
