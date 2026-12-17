library verilog;
use verilog.vl_types.all;
library work;
entity loader is
    port(
        i_clk           : in     vl_logic;
        i_reset         : in     vl_logic;
        i_start         : in     vl_logic;
        i_ct            : in     vl_logic_vector(3 downto 0);
        i_desc          : in     work.npu_ctrl_pkg.desc_t;
        o_done          : out    vl_logic;
        o_w_re          : out    vl_logic;
        o_w_raddr       : out    vl_logic_vector(13 downto 0);
        i_w_rdata       : in     vl_logic_vector(15 downto 0);
        o_p_re          : out    vl_logic;
        o_p_raddr       : out    vl_logic_vector(11 downto 0);
        i_p_rdata       : in     vl_logic_vector(95 downto 0);
        o_wl_we         : out    vl_logic;
        o_wl_row        : out    vl_logic_vector(3 downto 0);
        o_wl_kslot      : out    vl_logic_vector(3 downto 0);
        o_wl_data       : out    vl_logic_vector(15 downto 0);
        o_pl_we         : out    vl_logic;
        o_pl_lane       : out    vl_logic_vector(3 downto 0);
        o_pl_bias       : out    vl_logic_vector(31 downto 0);
        o_pl_m0         : out    vl_logic_vector(31 downto 0);
        o_pl_shift      : out    vl_logic_vector(4 downto 0)
    );
end loader;
