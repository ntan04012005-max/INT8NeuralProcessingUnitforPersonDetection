library verilog;
use verilog.vl_types.all;
library work;
entity pool_unit is
    port(
        i_clk           : in     vl_logic;
        i_reset         : in     vl_logic;
        i_start         : in     vl_logic;
        i_desc          : in     work.npu_ctrl_pkg.desc_t;
        o_done          : out    vl_logic;
        o_sram_re       : out    vl_logic;
        o_sram_raddr    : out    vl_logic_vector(11 downto 0);
        i_sram_rdata    : in     vl_logic_vector(15 downto 0);
        o_sram_we       : out    vl_logic;
        o_sram_waddr    : out    vl_logic_vector(11 downto 0);
        o_sram_wdata    : out    vl_logic_vector(15 downto 0);
        o_sram_wmask    : out    vl_logic_vector(15 downto 0)
    );
end pool_unit;
