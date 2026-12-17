library verilog;
use verilog.vl_types.all;
entity mac_core is
    generic(
        PIPE_MUL        : vl_logic := Hi1;
        ZERO_GATE       : vl_logic := Hi1;
        BYPASS          : vl_logic := Hi0;
        PW              : integer := 16;
        SUMW            : vl_logic_vector(31 downto 0);
        CW              : integer := 9
    );
    port(
        i_clk           : in     vl_logic;
        i_reset         : in     vl_logic;
        i_stall         : in     vl_logic;
        i_w_we          : in     vl_logic;
        i_w_row         : in     vl_logic_vector(3 downto 0);
        i_w_addr        : in     vl_logic_vector(3 downto 0);
        i_w_data        : in     vl_logic_vector(15 downto 0);
        i_in_valid      : in     vl_logic;
        i_mode_b        : in     vl_logic;
        i_row_en        : in     vl_logic_vector(15 downto 0);
        i_col_en        : in     vl_logic_vector(15 downto 0);
        i_kidx          : in     vl_logic_vector(3 downto 0);
        i_k_first       : in     vl_logic;
        i_k_last        : in     vl_logic;
        i_act_row       : in     vl_logic_vector(15 downto 0);
        i_act_pe        : in     vl_logic_vector(15 downto 0);
        i_in_zp         : in     vl_logic_vector(7 downto 0);
        o_psum          : out    vl_logic_vector(15 downto 0);
        o_psum_upd      : out    vl_logic;
        o_psum_valid    : out    vl_logic;
        o_psum_mask     : out    vl_logic_vector(15 downto 0);
        o_active_cnt    : out    vl_logic_vector;
        o_byp_cnt       : out    vl_logic_vector
    );
    attribute mti_svvh_generic_type : integer;
    attribute mti_svvh_generic_type of PIPE_MUL : constant is 2;
    attribute mti_svvh_generic_type of ZERO_GATE : constant is 2;
    attribute mti_svvh_generic_type of BYPASS : constant is 2;
    attribute mti_svvh_generic_type of PW : constant is 2;
    attribute mti_svvh_generic_type of SUMW : constant is 4;
    attribute mti_svvh_generic_type of CW : constant is 2;
end mac_core;
