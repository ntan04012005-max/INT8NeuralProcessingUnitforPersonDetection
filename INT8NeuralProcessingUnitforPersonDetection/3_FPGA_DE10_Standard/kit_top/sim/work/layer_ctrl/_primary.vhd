library verilog;
use verilog.vl_types.all;
library work;
entity layer_ctrl is
    port(
        i_clk           : in     vl_logic;
        i_reset         : in     vl_logic;
        i_start         : in     vl_logic;
        i_n_layers      : in     vl_logic_vector(4 downto 0);
        o_done          : out    vl_logic;
        o_busy          : out    vl_logic;
        o_desc_re       : out    vl_logic;
        o_desc_addr     : out    vl_logic_vector(4 downto 0);
        i_desc          : in     work.npu_ctrl_pkg.desc_t;
        o_desc_cur      : out    work.npu_ctrl_pkg.desc_t;
        o_cfg_load      : out    vl_logic;
        o_cfg_mode_b    : out    vl_logic;
        o_cfg_in_zp     : out    vl_logic_vector(7 downto 0);
        o_cfg_out_zp    : out    vl_logic_vector(7 downto 0);
        o_cfg_act_min   : out    vl_logic_vector(7 downto 0);
        o_cfg_act_max   : out    vl_logic_vector(7 downto 0);
        i_mac_idle      : in     vl_logic;
        o_pf_clr        : out    vl_logic;
        o_ld_start      : out    vl_logic;
        i_ld_done       : in     vl_logic;
        o_ag_start      : out    vl_logic;
        i_ag_done       : in     vl_logic;
        o_ct            : out    vl_logic_vector(3 downto 0);
        o_wb_start      : out    vl_logic;
        i_wb_done       : in     vl_logic;
        o_pool_start    : out    vl_logic;
        i_pool_done     : in     vl_logic
    );
end layer_ctrl;
