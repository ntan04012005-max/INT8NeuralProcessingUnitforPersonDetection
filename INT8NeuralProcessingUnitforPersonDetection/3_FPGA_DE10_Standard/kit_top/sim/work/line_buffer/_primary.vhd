library verilog;
use verilog.vl_types.all;
entity line_buffer is
    port(
        i_clk           : in     vl_logic;
        i_we            : in     vl_logic;
        i_wbank         : in     vl_logic_vector(1 downto 0);
        i_waddr         : in     vl_logic_vector(5 downto 0);
        i_wdata         : in     vl_logic_vector(15 downto 0);
        i_re            : in     vl_logic;
        i_raddr         : in     vl_logic_vector(5 downto 0);
        o_rdata         : out    vl_logic_vector(2 downto 0)
    );
end line_buffer;
