library verilog;
use verilog.vl_types.all;
entity npu_top is
    generic(
        PIPE_MUL        : vl_logic := Hi1;
        ZERO_GATE       : vl_logic := Hi1;
        BYPASS          : vl_logic := Hi1;
        OB_DEPTH        : integer := 16
    );
    port(
        i_clk           : in     vl_logic;
        i_reset         : in     vl_logic;
        i_host_we       : in     vl_logic;
        i_host_re       : in     vl_logic;
        i_host_sel      : in     vl_logic_vector(1 downto 0);
        i_host_addr     : in     vl_logic_vector(17 downto 0);
        i_host_wdata    : in     vl_logic_vector(31 downto 0);
        o_host_rdata    : out    vl_logic_vector(31 downto 0);
        i_start         : in     vl_logic;
        i_n_layers      : in     vl_logic_vector(4 downto 0);
        o_done          : out    vl_logic;
        o_busy          : out    vl_logic;
        o_layer         : out    vl_logic_vector(4 downto 0);
        o_pf_beats      : out    vl_logic_vector(31 downto 0);
        o_pf_active     : out    vl_logic_vector(31 downto 0);
        o_pf_stall      : out    vl_logic_vector(31 downto 0);
        o_pf_bypass     : out    vl_logic_vector(31 downto 0);
        o_dbg_act_we    : out    vl_logic;
        o_dbg_act_waddr : out    vl_logic_vector(11 downto 0);
        o_dbg_act_wdata : out    vl_logic_vector(127 downto 0);
        o_dbg_act_wmask : out    vl_logic_vector(15 downto 0)
    );
    attribute mti_svvh_generic_type : integer;
    attribute mti_svvh_generic_type of PIPE_MUL : constant is 2;
    attribute mti_svvh_generic_type of ZERO_GATE : constant is 2;
    attribute mti_svvh_generic_type of BYPASS : constant is 2;
    attribute mti_svvh_generic_type of OB_DEPTH : constant is 2;
end npu_top;
