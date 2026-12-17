library verilog;
use verilog.vl_types.all;
entity act_sram is
    port(
        i_clk           : in     vl_logic;
        i_re            : in     vl_logic;
        i_raddr         : in     vl_logic_vector(11 downto 0);
        o_rdata         : out    vl_logic_vector(15 downto 0);
        i_we            : in     vl_logic;
        i_waddr         : in     vl_logic_vector(11 downto 0);
        i_wdata         : in     vl_logic_vector(15 downto 0);
        i_wmask         : in     vl_logic_vector(15 downto 0)
    );
end act_sram;
