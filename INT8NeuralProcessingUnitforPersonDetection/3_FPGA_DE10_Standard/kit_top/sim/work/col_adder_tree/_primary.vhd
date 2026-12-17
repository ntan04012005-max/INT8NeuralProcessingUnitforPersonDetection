library verilog;
use verilog.vl_types.all;
entity col_adder_tree is
    generic(
        N               : integer := 16;
        IN_W            : integer := 16;
        OUT_W           : vl_logic_vector(31 downto 0)
    );
    port(
        i_in            : in     vl_logic_vector;
        o_sum           : out    vl_logic_vector
    );
    attribute mti_svvh_generic_type : integer;
    attribute mti_svvh_generic_type of N : constant is 2;
    attribute mti_svvh_generic_type of IN_W : constant is 2;
    attribute mti_svvh_generic_type of OUT_W : constant is 4;
end col_adder_tree;
