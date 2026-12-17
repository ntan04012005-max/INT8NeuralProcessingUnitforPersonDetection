library verilog;
use verilog.vl_types.all;
entity npu_datapath is
    generic(
        PIPE_MUL        : vl_logic := Hi1;
        ZERO_GATE       : vl_logic := Hi1;
        BYPASS          : vl_logic := Hi1;
        OB_DEPTH        : integer := 16;
        PF_W            : integer := 32
    );
    port(
        i_clk           : in     vl_logic;
        i_reset         : in     vl_logic;
        i_cfg_load      : in     vl_logic;
        i_cfg_mode_b    : in     vl_logic;
        i_cfg_in_zp     : in     vl_logic_vector(7 downto 0);
        i_cfg_out_zp    : in     vl_logic_vector(7 downto 0);
        i_cfg_act_min   : in     vl_logic_vector(7 downto 0);
        i_cfg_act_max   : in     vl_logic_vector(7 downto 0);
        i_wl_we         : in     vl_logic;
        i_wl_row        : in     vl_logic_vector(3 downto 0);
        i_wl_kslot      : in     vl_logic_vector(3 downto 0);
        i_wl_data       : in     vl_logic_vector(15 downto 0);
        i_bt_valid      : in     vl_logic;
        o_bt_ready      : out    vl_logic;
        i_bt_row_en     : in     vl_logic_vector(15 downto 0);
        i_bt_col_en     : in     vl_logic_vector(15 downto 0);
        i_bt_kslot      : in     vl_logic_vector(3 downto 0);
        i_bt_k_first    : in     vl_logic;
        i_bt_k_last     : in     vl_logic;
        i_bt_act_row    : in     vl_logic_vector(15 downto 0);
        i_bt_ncol       : in     vl_logic_vector(1 downto 0);
        i_bt_act_col    : in     vl_logic_vector(2 downto 0);
        i_pl_we         : in     vl_logic;
        i_pl_lane       : in     vl_logic_vector(3 downto 0);
        i_pl_bias       : in     vl_logic_vector(31 downto 0);
        i_pl_m0         : in     vl_logic_vector(31 downto 0);
        i_pl_shift      : in     vl_logic_vector(4 downto 0);
        o_ob_valid      : out    vl_logic;
        i_ob_ready      : in     vl_logic;
        o_ob_data       : out    vl_logic_vector(15 downto 0);
        o_ob_mask       : out    vl_logic_vector(15 downto 0);
        o_mac_idle      : out    vl_logic;
        i_pf_clr        : in     vl_logic;
        o_pf_beats      : out    vl_logic_vector;
        o_pf_active     : out    vl_logic_vector;
        o_pf_stall      : out    vl_logic_vector;
        o_pf_bypass     : out    vl_logic_vector
    );
    attribute mti_svvh_generic_type : integer;
    attribute mti_svvh_generic_type of PIPE_MUL : constant is 2;
    attribute mti_svvh_generic_type of ZERO_GATE : constant is 2;
    attribute mti_svvh_generic_type of BYPASS : constant is 2;
    attribute mti_svvh_generic_type of OB_DEPTH : constant is 2;
    attribute mti_svvh_generic_type of PF_W : constant is 2;
end npu_datapath;
