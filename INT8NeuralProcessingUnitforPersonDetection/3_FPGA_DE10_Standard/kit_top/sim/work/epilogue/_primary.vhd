library verilog;
use verilog.vl_types.all;
entity epilogue is
    port(
        i_clk           : in     vl_logic;
        i_reset         : in     vl_logic;
        i_valid         : in     vl_logic;
        o_ready         : out    vl_logic;
        i_acc           : in     vl_logic_vector(15 downto 0);
        i_mask          : in     vl_logic_vector(15 downto 0);
        i_pl_we         : in     vl_logic;
        i_pl_lane       : in     vl_logic_vector(3 downto 0);
        i_pl_bias       : in     vl_logic_vector(31 downto 0);
        i_pl_m0         : in     vl_logic_vector(31 downto 0);
        i_pl_shift      : in     vl_logic_vector(4 downto 0);
        i_out_zp        : in     vl_logic_vector(7 downto 0);
        i_act_min       : in     vl_logic_vector(7 downto 0);
        i_act_max       : in     vl_logic_vector(7 downto 0);
        o_valid         : out    vl_logic;
        i_ready         : in     vl_logic;
        o_data          : out    vl_logic_vector(15 downto 0);
        o_mask          : out    vl_logic_vector(15 downto 0)
    );
end epilogue;
