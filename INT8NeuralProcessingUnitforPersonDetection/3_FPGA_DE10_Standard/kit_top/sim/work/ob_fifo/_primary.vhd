library verilog;
use verilog.vl_types.all;
entity ob_fifo is
    generic(
        W               : integer := 8;
        DEPTH           : integer := 16;
        CNT_W           : vl_logic_vector(31 downto 0)
    );
    port(
        i_clk           : in     vl_logic;
        i_reset         : in     vl_logic;
        i_valid         : in     vl_logic;
        o_ready         : out    vl_logic;
        i_data          : in     vl_logic_vector;
        o_valid         : out    vl_logic;
        i_ready         : in     vl_logic;
        o_data          : out    vl_logic_vector;
        o_count         : out    vl_logic_vector
    );
    attribute mti_svvh_generic_type : integer;
    attribute mti_svvh_generic_type of W : constant is 2;
    attribute mti_svvh_generic_type of DEPTH : constant is 2;
    attribute mti_svvh_generic_type of CNT_W : constant is 4;
end ob_fifo;
