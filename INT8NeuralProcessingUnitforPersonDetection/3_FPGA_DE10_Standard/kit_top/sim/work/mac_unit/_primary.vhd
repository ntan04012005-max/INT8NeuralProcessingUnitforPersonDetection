library verilog;
use verilog.vl_types.all;
entity mac_unit is
    generic(
        WIDTH           : integer := 8;
        KT_DEPTH        : integer := 16;
        PIPE_MUL        : vl_logic := Hi1;
        ZERO_GATE       : vl_logic := Hi1;
        BYPASS          : vl_logic := Hi0;
        KW              : vl_logic_vector(31 downto 0)
    );
    port(
        clk             : in     vl_logic;
        reset           : in     vl_logic;
        stall           : in     vl_logic;
        w_we            : in     vl_logic;
        w_addr          : in     vl_logic_vector;
        w_data          : in     vl_logic_vector;
        in_en           : in     vl_logic;
        act_in          : in     vl_logic_vector;
        kidx            : in     vl_logic_vector;
        in_zp           : in     vl_logic_vector;
        prod_out        : out    vl_logic_vector;
        gated_out       : out    vl_logic;
        byp_out         : out    vl_logic
    );
    attribute mti_svvh_generic_type : integer;
    attribute mti_svvh_generic_type of WIDTH : constant is 2;
    attribute mti_svvh_generic_type of KT_DEPTH : constant is 2;
    attribute mti_svvh_generic_type of PIPE_MUL : constant is 2;
    attribute mti_svvh_generic_type of ZERO_GATE : constant is 2;
    attribute mti_svvh_generic_type of BYPASS : constant is 2;
    attribute mti_svvh_generic_type of KW : constant is 4;
end mac_unit;
