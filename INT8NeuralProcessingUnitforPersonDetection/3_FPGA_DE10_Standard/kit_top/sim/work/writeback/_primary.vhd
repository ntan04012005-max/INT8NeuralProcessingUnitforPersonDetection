library verilog;
use verilog.vl_types.all;
library work;
entity writeback is
    port(
        i_clk           : in     vl_logic;
        i_reset         : in     vl_logic;
        i_start         : in     vl_logic;
        i_desc          : in     work.npu_ctrl_pkg.desc_t;
        o_done          : out    vl_logic;
        i_ob_valid      : in     vl_logic;
        o_ob_ready      : out    vl_logic;
        i_ob_data       : in     vl_logic_vector(15 downto 0);
        i_ob_mask       : in     vl_logic_vector(15 downto 0);
        o_sram_we       : out    vl_logic;
        o_sram_waddr    : out    vl_logic_vector(11 downto 0);
        o_sram_wdata    : out    vl_logic_vector(15 downto 0);
        o_sram_wmask    : out    vl_logic_vector(15 downto 0)
    );
end writeback;
