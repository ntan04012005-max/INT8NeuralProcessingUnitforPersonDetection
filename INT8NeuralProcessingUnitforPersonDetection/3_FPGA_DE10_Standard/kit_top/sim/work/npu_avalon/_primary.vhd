library verilog;
use verilog.vl_types.all;
entity npu_avalon is
    generic(
        N_LAYERS_DEFAULT: integer := 29
    );
    port(
        clk             : in     vl_logic;
        reset           : in     vl_logic;
        avs_address     : in     vl_logic_vector(22 downto 0);
        avs_read        : in     vl_logic;
        avs_write       : in     vl_logic;
        avs_writedata   : in     vl_logic_vector(31 downto 0);
        avs_readdata    : out    vl_logic_vector(31 downto 0);
        avs_readdatavalid: out    vl_logic;
        avs_waitrequest : out    vl_logic;
        key_start       : in     vl_logic;
        o_busy          : out    vl_logic;
        o_done          : out    vl_logic;
        o_person        : out    vl_logic;
        o_logit0        : out    vl_logic_vector(7 downto 0);
        o_logit1        : out    vl_logic_vector(7 downto 0);
        o_cycles        : out    vl_logic_vector(31 downto 0)
    );
    attribute mti_svvh_generic_type : integer;
    attribute mti_svvh_generic_type of N_LAYERS_DEFAULT : constant is 2;
end npu_avalon;
