library verilog;
use verilog.vl_types.all;
entity ram_1r1w is
    generic(
        BYTES           : integer := 16;
        DEPTH           : integer := 4096;
        AW              : vl_logic_vector(31 downto 0)
    );
    port(
        i_clk           : in     vl_logic;
        i_re            : in     vl_logic;
        i_raddr         : in     vl_logic_vector;
        o_rdata         : out    vl_logic_vector;
        i_we            : in     vl_logic;
        i_waddr         : in     vl_logic_vector;
        i_wdata         : in     vl_logic_vector;
        i_wmask         : in     vl_logic_vector
    );
    attribute mti_svvh_generic_type : integer;
    attribute mti_svvh_generic_type of BYTES : constant is 2;
    attribute mti_svvh_generic_type of DEPTH : constant is 2;
    attribute mti_svvh_generic_type of AW : constant is 4;
end ram_1r1w;
