library verilog;
use verilog.vl_types.all;
library work;
entity addr_gen is
    port(
        i_clk           : in     vl_logic;
        i_reset         : in     vl_logic;
        i_start         : in     vl_logic;
        i_ct            : in     vl_logic_vector(3 downto 0);
        i_desc          : in     work.npu_ctrl_pkg.desc_t;
        o_done          : out    vl_logic;
        o_sram_re       : out    vl_logic;
        o_sram_raddr    : out    vl_logic_vector(11 downto 0);
        i_sram_rdata    : in     vl_logic_vector(15 downto 0);
        o_lb_we         : out    vl_logic;
        o_lb_wbank      : out    vl_logic_vector(1 downto 0);
        o_lb_waddr      : out    vl_logic_vector(5 downto 0);
        o_lb_wdata      : out    vl_logic_vector(15 downto 0);
        o_lb_re         : out    vl_logic;
        o_lb_raddr      : out    vl_logic_vector(5 downto 0);
        i_lb_rdata      : in     vl_logic_vector(2 downto 0);
        o_bt_valid      : out    vl_logic;
        i_bt_ready      : in     vl_logic;
        o_bt_row_en     : out    vl_logic_vector(15 downto 0);
        o_bt_col_en     : out    vl_logic_vector(15 downto 0);
        o_bt_kslot      : out    vl_logic_vector(3 downto 0);
        o_bt_k_first    : out    vl_logic;
        o_bt_k_last     : out    vl_logic;
        o_bt_act_row    : out    vl_logic_vector(15 downto 0);
        o_bt_ncol       : out    vl_logic_vector(1 downto 0);
        o_bt_act_col    : out    vl_logic_vector(2 downto 0)
    );
end addr_gen;
