library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
entity layer1_conv1_datapath is
    port (
        clk           : in  std_logic;
        rst_n         : in  std_logic;

        -- input (4 x 10 x 10 Q5.7)
        in_we         : in  std_logic;
        in_wr_ch      : in  unsigned(1 downto 0); -- 0..3
        in_wr_row     : in  unsigned(3 downto 0); -- 0..9
        in_wr_col     : in  unsigned(3 downto 0); -- 0..9
        in_data       : in  std_logic_vector(11 downto 0);

        -- control signals for layer1_conv1_fsm
        en_param      : in  std_logic;
        in_ch         : in  unsigned(1 downto 0); -- 0..3
        in_row        : in  unsigned(3 downto 0); -- 0..9
        in_col        : in  unsigned(3 downto 0); -- 0..9
        in_pad_zero   : in  std_logic;
        out_ch        : in  unsigned(1 downto 0); -- 0..3
        out_row       : in  unsigned(3 downto 0); -- 0..9
        out_col       : in  unsigned(3 downto 0); -- 0..9
        k_row         : in  unsigned(1 downto 0); -- 0..2
        k_col         : in  unsigned(1 downto 0); -- 0..2
        mul_start     : in  std_logic;
        acc_load_bias : in  std_logic;
        en_acc        : in  std_logic;
        en_out_reg    : in  std_logic;

        mul_done      : out std_logic;
        add_overflow  : out std_logic;

        -- output (4 x 10 x 10 Q5.7)
        out_rd_ch     : in  unsigned(1 downto 0); -- 0..3
        out_rd_row    : in  unsigned(3 downto 0); -- 0..9
        out_rd_col    : in  unsigned(3 downto 0); -- 0..9
        out_data      : out std_logic_vector(11 downto 0)
    );
end entity layer1_conv1_datapath;

architecture structural of layer1_conv1_datapath is

    -- weight format: w_<out_ch>_<in_ch>_<k_row>_<k_col>
    -- out_ch = 0
    signal w_0_0_0_0, w_0_0_0_1, w_0_0_0_2 : std_logic_vector(11 downto 0);
    signal w_0_0_1_0, w_0_0_1_1, w_0_0_1_2 : std_logic_vector(11 downto 0);
    signal w_0_0_2_0, w_0_0_2_1, w_0_0_2_2 : std_logic_vector(11 downto 0);
    signal w_0_1_0_0, w_0_1_0_1, w_0_1_0_2 : std_logic_vector(11 downto 0);
    signal w_0_1_1_0, w_0_1_1_1, w_0_1_1_2 : std_logic_vector(11 downto 0);
    signal w_0_1_2_0, w_0_1_2_1, w_0_1_2_2 : std_logic_vector(11 downto 0);
    signal w_0_2_0_0, w_0_2_0_1, w_0_2_0_2 : std_logic_vector(11 downto 0);
    signal w_0_2_1_0, w_0_2_1_1, w_0_2_1_2 : std_logic_vector(11 downto 0);
    signal w_0_2_2_0, w_0_2_2_1, w_0_2_2_2 : std_logic_vector(11 downto 0);
    signal w_0_3_0_0, w_0_3_0_1, w_0_3_0_2 : std_logic_vector(11 downto 0);
    signal w_0_3_1_0, w_0_3_1_1, w_0_3_1_2 : std_logic_vector(11 downto 0);
    signal w_0_3_2_0, w_0_3_2_1, w_0_3_2_2 : std_logic_vector(11 downto 0);
    -- out_ch = 1
    signal w_1_0_0_0, w_1_0_0_1, w_1_0_0_2 : std_logic_vector(11 downto 0);
    signal w_1_0_1_0, w_1_0_1_1, w_1_0_1_2 : std_logic_vector(11 downto 0);
    signal w_1_0_2_0, w_1_0_2_1, w_1_0_2_2 : std_logic_vector(11 downto 0);
    signal w_1_1_0_0, w_1_1_0_1, w_1_1_0_2 : std_logic_vector(11 downto 0);
    signal w_1_1_1_0, w_1_1_1_1, w_1_1_1_2 : std_logic_vector(11 downto 0);
    signal w_1_1_2_0, w_1_1_2_1, w_1_1_2_2 : std_logic_vector(11 downto 0);
    signal w_1_2_0_0, w_1_2_0_1, w_1_2_0_2 : std_logic_vector(11 downto 0);
    signal w_1_2_1_0, w_1_2_1_1, w_1_2_1_2 : std_logic_vector(11 downto 0);
    signal w_1_2_2_0, w_1_2_2_1, w_1_2_2_2 : std_logic_vector(11 downto 0);
    signal w_1_3_0_0, w_1_3_0_1, w_1_3_0_2 : std_logic_vector(11 downto 0);
    signal w_1_3_1_0, w_1_3_1_1, w_1_3_1_2 : std_logic_vector(11 downto 0);
    signal w_1_3_2_0, w_1_3_2_1, w_1_3_2_2 : std_logic_vector(11 downto 0);
    -- out_ch = 2
    signal w_2_0_0_0, w_2_0_0_1, w_2_0_0_2 : std_logic_vector(11 downto 0);
    signal w_2_0_1_0, w_2_0_1_1, w_2_0_1_2 : std_logic_vector(11 downto 0);
    signal w_2_0_2_0, w_2_0_2_1, w_2_0_2_2 : std_logic_vector(11 downto 0);
    signal w_2_1_0_0, w_2_1_0_1, w_2_1_0_2 : std_logic_vector(11 downto 0);
    signal w_2_1_1_0, w_2_1_1_1, w_2_1_1_2 : std_logic_vector(11 downto 0);
    signal w_2_1_2_0, w_2_1_2_1, w_2_1_2_2 : std_logic_vector(11 downto 0);
    signal w_2_2_0_0, w_2_2_0_1, w_2_2_0_2 : std_logic_vector(11 downto 0);
    signal w_2_2_1_0, w_2_2_1_1, w_2_2_1_2 : std_logic_vector(11 downto 0);
    signal w_2_2_2_0, w_2_2_2_1, w_2_2_2_2 : std_logic_vector(11 downto 0);
    signal w_2_3_0_0, w_2_3_0_1, w_2_3_0_2 : std_logic_vector(11 downto 0);
    signal w_2_3_1_0, w_2_3_1_1, w_2_3_1_2 : std_logic_vector(11 downto 0);
    signal w_2_3_2_0, w_2_3_2_1, w_2_3_2_2 : std_logic_vector(11 downto 0);
    -- out_ch = 3
    signal w_3_0_0_0, w_3_0_0_1, w_3_0_0_2 : std_logic_vector(11 downto 0);
    signal w_3_0_1_0, w_3_0_1_1, w_3_0_1_2 : std_logic_vector(11 downto 0);
    signal w_3_0_2_0, w_3_0_2_1, w_3_0_2_2 : std_logic_vector(11 downto 0);
    signal w_3_1_0_0, w_3_1_0_1, w_3_1_0_2 : std_logic_vector(11 downto 0);
    signal w_3_1_1_0, w_3_1_1_1, w_3_1_1_2 : std_logic_vector(11 downto 0);
    signal w_3_1_2_0, w_3_1_2_1, w_3_1_2_2 : std_logic_vector(11 downto 0);
    signal w_3_2_0_0, w_3_2_0_1, w_3_2_0_2 : std_logic_vector(11 downto 0);
    signal w_3_2_1_0, w_3_2_1_1, w_3_2_1_2 : std_logic_vector(11 downto 0);
    signal w_3_2_2_0, w_3_2_2_1, w_3_2_2_2 : std_logic_vector(11 downto 0);
    signal w_3_3_0_0, w_3_3_0_1, w_3_3_0_2 : std_logic_vector(11 downto 0);
    signal w_3_3_1_0, w_3_3_1_1, w_3_3_1_2 : std_logic_vector(11 downto 0);
    signal w_3_3_2_0, w_3_3_2_1, w_3_3_2_2 : std_logic_vector(11 downto 0);

    -- Bias DFF outputs
    signal b_0, b_1, b_2, b_3 : std_logic_vector(11 downto 0);

    -- Input feature map signals (4 x 10 x 10)
    signal in_we0, in_we1, in_we2, in_we3   : std_logic;
    signal in_q0, in_q1, in_q2, in_q3       : std_logic_vector(11 downto 0);
    signal in_map_q                         : std_logic_vector(11 downto 0);

    -- Output feature map signals (4 x 10 x 10)
    signal out_we0, out_we1, out_we2, out_we3 : std_logic;
    signal out_q0, out_q1, out_q2, out_q3     : std_logic_vector(11 downto 0);

    -- Weight mux select key: out_ch(2) & in_ch(2) & k_row(2) & k_col(2)
    signal w_sel_key    : std_logic_vector(7 downto 0);

    -- MAC & ReLU signals
    signal sel_pixel    : std_logic_vector(11 downto 0);
    signal sel_weight   : std_logic_vector(11 downto 0);
    signal sel_bias     : std_logic_vector(11 downto 0);
    signal mul_prod     : signed(11 downto 0);
    signal acc_d        : std_logic_vector(11 downto 0);
    signal acc_q        : std_logic_vector(11 downto 0);
    signal acc_sum      : std_logic_vector(11 downto 0);
    signal relu_lt_zero : std_logic;
    signal relu_out     : std_logic_vector(11 downto 0);

begin

    -- out_ch=0, in_ch=0
    dff_w_0_0_0_0 : entity work.dff_12bit port map (clk => clk, d => "111110011111", en => en_param, q => w_0_0_0_0); --  -97
    dff_w_0_0_0_1 : entity work.dff_12bit port map (clk => clk, d => "111110100010", en => en_param, q => w_0_0_0_1); --  -94
    dff_w_0_0_0_2 : entity work.dff_12bit port map (clk => clk, d => "000001011100", en => en_param, q => w_0_0_0_2); --  +92
    dff_w_0_0_1_0 : entity work.dff_12bit port map (clk => clk, d => "111110011000", en => en_param, q => w_0_0_1_0); -- -104
    dff_w_0_0_1_1 : entity work.dff_12bit port map (clk => clk, d => "000001001101", en => en_param, q => w_0_0_1_1); --  +77
    dff_w_0_0_1_2 : entity work.dff_12bit port map (clk => clk, d => "000001000111", en => en_param, q => w_0_0_1_2); --  +71
    dff_w_0_0_2_0 : entity work.dff_12bit port map (clk => clk, d => "000000110101", en => en_param, q => w_0_0_2_0); --  +53
    dff_w_0_0_2_1 : entity work.dff_12bit port map (clk => clk, d => "111111000011", en => en_param, q => w_0_0_2_1); --  -61
    dff_w_0_0_2_2 : entity work.dff_12bit port map (clk => clk, d => "000000010101", en => en_param, q => w_0_0_2_2); --  +21
    -- out_ch=0, in_ch=1
    dff_w_0_1_0_0 : entity work.dff_12bit port map (clk => clk, d => "111111111010", en => en_param, q => w_0_1_0_0); --   -6
    dff_w_0_1_0_1 : entity work.dff_12bit port map (clk => clk, d => "000000011010", en => en_param, q => w_0_1_0_1); --  +26
    dff_w_0_1_0_2 : entity work.dff_12bit port map (clk => clk, d => "000000011001", en => en_param, q => w_0_1_0_2); --  +25
    dff_w_0_1_1_0 : entity work.dff_12bit port map (clk => clk, d => "111111010000", en => en_param, q => w_0_1_1_0); --  -48
    dff_w_0_1_1_1 : entity work.dff_12bit port map (clk => clk, d => "000001001001", en => en_param, q => w_0_1_1_1); --  +73
    dff_w_0_1_1_2 : entity work.dff_12bit port map (clk => clk, d => "000000100011", en => en_param, q => w_0_1_1_2); --  +35
    dff_w_0_1_2_0 : entity work.dff_12bit port map (clk => clk, d => "000000011010", en => en_param, q => w_0_1_2_0); --  +26
    dff_w_0_1_2_1 : entity work.dff_12bit port map (clk => clk, d => "111111110101", en => en_param, q => w_0_1_2_1); --  -11
    dff_w_0_1_2_2 : entity work.dff_12bit port map (clk => clk, d => "111111001100", en => en_param, q => w_0_1_2_2); --  -52
    -- out_ch=0, in_ch=2
    dff_w_0_2_0_0 : entity work.dff_12bit port map (clk => clk, d => "000000000011", en => en_param, q => w_0_2_0_0); --   +3
    dff_w_0_2_0_1 : entity work.dff_12bit port map (clk => clk, d => "111111011110", en => en_param, q => w_0_2_0_1); --  -34
    dff_w_0_2_0_2 : entity work.dff_12bit port map (clk => clk, d => "000000010100", en => en_param, q => w_0_2_0_2); --  +20
    dff_w_0_2_1_0 : entity work.dff_12bit port map (clk => clk, d => "000000100011", en => en_param, q => w_0_2_1_0); --  +35
    dff_w_0_2_1_1 : entity work.dff_12bit port map (clk => clk, d => "111110111111", en => en_param, q => w_0_2_1_1); --  -65
    dff_w_0_2_1_2 : entity work.dff_12bit port map (clk => clk, d => "000000011111", en => en_param, q => w_0_2_1_2); --  +31
    dff_w_0_2_2_0 : entity work.dff_12bit port map (clk => clk, d => "000000011000", en => en_param, q => w_0_2_2_0); --  +24
    dff_w_0_2_2_1 : entity work.dff_12bit port map (clk => clk, d => "000000100110", en => en_param, q => w_0_2_2_1); --  +38
    dff_w_0_2_2_2 : entity work.dff_12bit port map (clk => clk, d => "111111101011", en => en_param, q => w_0_2_2_2); --  -21
    -- out_ch=0, in_ch=3
    dff_w_0_3_0_0 : entity work.dff_12bit port map (clk => clk, d => "111111011010", en => en_param, q => w_0_3_0_0); --  -38
    dff_w_0_3_0_1 : entity work.dff_12bit port map (clk => clk, d => "111111011101", en => en_param, q => w_0_3_0_1); --  -35
    dff_w_0_3_0_2 : entity work.dff_12bit port map (clk => clk, d => "111111001001", en => en_param, q => w_0_3_0_2); --  -55
    dff_w_0_3_1_0 : entity work.dff_12bit port map (clk => clk, d => "111111100001", en => en_param, q => w_0_3_1_0); --  -31
    dff_w_0_3_1_1 : entity work.dff_12bit port map (clk => clk, d => "111111111101", en => en_param, q => w_0_3_1_1); --   -3
    dff_w_0_3_1_2 : entity work.dff_12bit port map (clk => clk, d => "111111101001", en => en_param, q => w_0_3_1_2); --  -23
    dff_w_0_3_2_0 : entity work.dff_12bit port map (clk => clk, d => "000000010010", en => en_param, q => w_0_3_2_0); --  +18
    dff_w_0_3_2_1 : entity work.dff_12bit port map (clk => clk, d => "000000111111", en => en_param, q => w_0_3_2_1); --  +63
    dff_w_0_3_2_2 : entity work.dff_12bit port map (clk => clk, d => "111111100111", en => en_param, q => w_0_3_2_2); --  -25
    -- out_ch=1, in_ch=0
    dff_w_1_0_0_0 : entity work.dff_12bit port map (clk => clk, d => "000000100000", en => en_param, q => w_1_0_0_0); --  +32
    dff_w_1_0_0_1 : entity work.dff_12bit port map (clk => clk, d => "111111000011", en => en_param, q => w_1_0_0_1); --  -61
    dff_w_1_0_0_2 : entity work.dff_12bit port map (clk => clk, d => "000001000101", en => en_param, q => w_1_0_0_2); --  +69
    dff_w_1_0_1_0 : entity work.dff_12bit port map (clk => clk, d => "111111100101", en => en_param, q => w_1_0_1_0); --  -27
    dff_w_1_0_1_1 : entity work.dff_12bit port map (clk => clk, d => "000000100000", en => en_param, q => w_1_0_1_1); --  +32
    dff_w_1_0_1_2 : entity work.dff_12bit port map (clk => clk, d => "111111101101", en => en_param, q => w_1_0_1_2); --  -19
    dff_w_1_0_2_0 : entity work.dff_12bit port map (clk => clk, d => "000000010100", en => en_param, q => w_1_0_2_0); --  +20
    dff_w_1_0_2_1 : entity work.dff_12bit port map (clk => clk, d => "111111111110", en => en_param, q => w_1_0_2_1); --   -2
    dff_w_1_0_2_2 : entity work.dff_12bit port map (clk => clk, d => "111111101010", en => en_param, q => w_1_0_2_2); --  -22
    -- out_ch=1, in_ch=1
    dff_w_1_1_0_0 : entity work.dff_12bit port map (clk => clk, d => "000000000010", en => en_param, q => w_1_1_0_0); --   +2
    dff_w_1_1_0_1 : entity work.dff_12bit port map (clk => clk, d => "000000001100", en => en_param, q => w_1_1_0_1); --  +12
    dff_w_1_1_0_2 : entity work.dff_12bit port map (clk => clk, d => "111111111110", en => en_param, q => w_1_1_0_2); --   -2
    dff_w_1_1_1_0 : entity work.dff_12bit port map (clk => clk, d => "111110001110", en => en_param, q => w_1_1_1_0); -- -114
    dff_w_1_1_1_1 : entity work.dff_12bit port map (clk => clk, d => "000000111011", en => en_param, q => w_1_1_1_1); --  +59
    dff_w_1_1_1_2 : entity work.dff_12bit port map (clk => clk, d => "111111001101", en => en_param, q => w_1_1_1_2); --  -51
    dff_w_1_1_2_0 : entity work.dff_12bit port map (clk => clk, d => "000000111001", en => en_param, q => w_1_1_2_0); --  +57
    dff_w_1_1_2_1 : entity work.dff_12bit port map (clk => clk, d => "111111101001", en => en_param, q => w_1_1_2_1); --  -23
    dff_w_1_1_2_2 : entity work.dff_12bit port map (clk => clk, d => "111111010110", en => en_param, q => w_1_1_2_2); --  -42
    -- out_ch=1, in_ch=2
    dff_w_1_2_0_0 : entity work.dff_12bit port map (clk => clk, d => "000000101101", en => en_param, q => w_1_2_0_0); --  +45
    dff_w_1_2_0_1 : entity work.dff_12bit port map (clk => clk, d => "111111101101", en => en_param, q => w_1_2_0_1); --  -19
    dff_w_1_2_0_2 : entity work.dff_12bit port map (clk => clk, d => "111111101110", en => en_param, q => w_1_2_0_2); --  -18
    dff_w_1_2_1_0 : entity work.dff_12bit port map (clk => clk, d => "111111111110", en => en_param, q => w_1_2_1_0); --   -2
    dff_w_1_2_1_1 : entity work.dff_12bit port map (clk => clk, d => "111111100000", en => en_param, q => w_1_2_1_1); --  -32
    dff_w_1_2_1_2 : entity work.dff_12bit port map (clk => clk, d => "000000101111", en => en_param, q => w_1_2_1_2); --  +47
    dff_w_1_2_2_0 : entity work.dff_12bit port map (clk => clk, d => "111111011011", en => en_param, q => w_1_2_2_0); --  -37
    dff_w_1_2_2_1 : entity work.dff_12bit port map (clk => clk, d => "000000000000", en => en_param, q => w_1_2_2_1); --   +0
    dff_w_1_2_2_2 : entity work.dff_12bit port map (clk => clk, d => "000000100011", en => en_param, q => w_1_2_2_2); --  +35
    -- out_ch=1, in_ch=3
    dff_w_1_3_0_0 : entity work.dff_12bit port map (clk => clk, d => "111111100101", en => en_param, q => w_1_3_0_0); --  -27
    dff_w_1_3_0_1 : entity work.dff_12bit port map (clk => clk, d => "111111100011", en => en_param, q => w_1_3_0_1); --  -29
    dff_w_1_3_0_2 : entity work.dff_12bit port map (clk => clk, d => "000000010101", en => en_param, q => w_1_3_0_2); --  +21
    dff_w_1_3_1_0 : entity work.dff_12bit port map (clk => clk, d => "000000000100", en => en_param, q => w_1_3_1_0); --   +4
    dff_w_1_3_1_1 : entity work.dff_12bit port map (clk => clk, d => "111111101101", en => en_param, q => w_1_3_1_1); --  -19
    dff_w_1_3_1_2 : entity work.dff_12bit port map (clk => clk, d => "000000001111", en => en_param, q => w_1_3_1_2); --  +15
    dff_w_1_3_2_0 : entity work.dff_12bit port map (clk => clk, d => "111111110010", en => en_param, q => w_1_3_2_0); --  -14
    dff_w_1_3_2_1 : entity work.dff_12bit port map (clk => clk, d => "111111111001", en => en_param, q => w_1_3_2_1); --   -7
    dff_w_1_3_2_2 : entity work.dff_12bit port map (clk => clk, d => "000000011110", en => en_param, q => w_1_3_2_2); --  +30
    -- out_ch=2, in_ch=0
    dff_w_2_0_0_0 : entity work.dff_12bit port map (clk => clk, d => "111111010001", en => en_param, q => w_2_0_0_0); --  -47
    dff_w_2_0_0_1 : entity work.dff_12bit port map (clk => clk, d => "000000010011", en => en_param, q => w_2_0_0_1); --  +19
    dff_w_2_0_0_2 : entity work.dff_12bit port map (clk => clk, d => "111111110001", en => en_param, q => w_2_0_0_2); --  -15
    dff_w_2_0_1_0 : entity work.dff_12bit port map (clk => clk, d => "111111111011", en => en_param, q => w_2_0_1_0); --   -5
    dff_w_2_0_1_1 : entity work.dff_12bit port map (clk => clk, d => "000000001111", en => en_param, q => w_2_0_1_1); --  +15
    dff_w_2_0_1_2 : entity work.dff_12bit port map (clk => clk, d => "111111101000", en => en_param, q => w_2_0_1_2); --  -24
    dff_w_2_0_2_0 : entity work.dff_12bit port map (clk => clk, d => "000000000100", en => en_param, q => w_2_0_2_0); --   +4
    dff_w_2_0_2_1 : entity work.dff_12bit port map (clk => clk, d => "111111110001", en => en_param, q => w_2_0_2_1); --  -15
    dff_w_2_0_2_2 : entity work.dff_12bit port map (clk => clk, d => "000000000100", en => en_param, q => w_2_0_2_2); --   +4
    -- out_ch=2, in_ch=1
    dff_w_2_1_0_0 : entity work.dff_12bit port map (clk => clk, d => "111111001110", en => en_param, q => w_2_1_0_0); --  -50
    dff_w_2_1_0_1 : entity work.dff_12bit port map (clk => clk, d => "111111111010", en => en_param, q => w_2_1_0_1); --   -6
    dff_w_2_1_0_2 : entity work.dff_12bit port map (clk => clk, d => "000000101000", en => en_param, q => w_2_1_0_2); --  +40
    dff_w_2_1_1_0 : entity work.dff_12bit port map (clk => clk, d => "000001000101", en => en_param, q => w_2_1_1_0); --  +69
    dff_w_2_1_1_1 : entity work.dff_12bit port map (clk => clk, d => "111110101001", en => en_param, q => w_2_1_1_1); --  -87
    dff_w_2_1_1_2 : entity work.dff_12bit port map (clk => clk, d => "000000100111", en => en_param, q => w_2_1_1_2); --  +39
    dff_w_2_1_2_0 : entity work.dff_12bit port map (clk => clk, d => "000000111111", en => en_param, q => w_2_1_2_0); --  +63
    dff_w_2_1_2_1 : entity work.dff_12bit port map (clk => clk, d => "111110100111", en => en_param, q => w_2_1_2_1); --  -89
    dff_w_2_1_2_2 : entity work.dff_12bit port map (clk => clk, d => "000000011111", en => en_param, q => w_2_1_2_2); --  +31
    -- out_ch=2, in_ch=2
    dff_w_2_2_0_0 : entity work.dff_12bit port map (clk => clk, d => "111111101000", en => en_param, q => w_2_2_0_0); --  -24
    dff_w_2_2_0_1 : entity work.dff_12bit port map (clk => clk, d => "000000001100", en => en_param, q => w_2_2_0_1); --  +12
    dff_w_2_2_0_2 : entity work.dff_12bit port map (clk => clk, d => "000000000000", en => en_param, q => w_2_2_0_2); --   +0
    dff_w_2_2_1_0 : entity work.dff_12bit port map (clk => clk, d => "111111010000", en => en_param, q => w_2_2_1_0); --  -48
    dff_w_2_2_1_1 : entity work.dff_12bit port map (clk => clk, d => "000000110100", en => en_param, q => w_2_2_1_1); --  +52
    dff_w_2_2_1_2 : entity work.dff_12bit port map (clk => clk, d => "000000011100", en => en_param, q => w_2_2_1_2); --  +28
    dff_w_2_2_2_0 : entity work.dff_12bit port map (clk => clk, d => "000000011011", en => en_param, q => w_2_2_2_0); --  +27
    dff_w_2_2_2_1 : entity work.dff_12bit port map (clk => clk, d => "000000101010", en => en_param, q => w_2_2_2_1); --  +42
    dff_w_2_2_2_2 : entity work.dff_12bit port map (clk => clk, d => "111110110000", en => en_param, q => w_2_2_2_2); --  -80
    -- out_ch=2, in_ch=3
    dff_w_2_3_0_0 : entity work.dff_12bit port map (clk => clk, d => "000000100101", en => en_param, q => w_2_3_0_0); --  +37
    dff_w_2_3_0_1 : entity work.dff_12bit port map (clk => clk, d => "000000001110", en => en_param, q => w_2_3_0_1); --  +14
    dff_w_2_3_0_2 : entity work.dff_12bit port map (clk => clk, d => "111111110000", en => en_param, q => w_2_3_0_2); --  -16
    dff_w_2_3_1_0 : entity work.dff_12bit port map (clk => clk, d => "111111110001", en => en_param, q => w_2_3_1_0); --  -15
    dff_w_2_3_1_1 : entity work.dff_12bit port map (clk => clk, d => "000000110111", en => en_param, q => w_2_3_1_1); --  +55
    dff_w_2_3_1_2 : entity work.dff_12bit port map (clk => clk, d => "111111101001", en => en_param, q => w_2_3_1_2); --  -23
    dff_w_2_3_2_0 : entity work.dff_12bit port map (clk => clk, d => "000000010011", en => en_param, q => w_2_3_2_0); --  +19
    dff_w_2_3_2_1 : entity work.dff_12bit port map (clk => clk, d => "000000011100", en => en_param, q => w_2_3_2_1); --  +28
    dff_w_2_3_2_2 : entity work.dff_12bit port map (clk => clk, d => "111111111101", en => en_param, q => w_2_3_2_2); --   -3
    -- out_ch=3, in_ch=0
    dff_w_3_0_0_0 : entity work.dff_12bit port map (clk => clk, d => "111111001010", en => en_param, q => w_3_0_0_0); --  -54
    dff_w_3_0_0_1 : entity work.dff_12bit port map (clk => clk, d => "000000000011", en => en_param, q => w_3_0_0_1); --   +3
    dff_w_3_0_0_2 : entity work.dff_12bit port map (clk => clk, d => "000000110011", en => en_param, q => w_3_0_0_2); --  +51
    dff_w_3_0_1_0 : entity work.dff_12bit port map (clk => clk, d => "111111001101", en => en_param, q => w_3_0_1_0); --  -51
    dff_w_3_0_1_1 : entity work.dff_12bit port map (clk => clk, d => "111110011111", en => en_param, q => w_3_0_1_1); --  -97
    dff_w_3_0_1_2 : entity work.dff_12bit port map (clk => clk, d => "111110101010", en => en_param, q => w_3_0_1_2); --  -86
    dff_w_3_0_2_0 : entity work.dff_12bit port map (clk => clk, d => "000000100101", en => en_param, q => w_3_0_2_0); --  +37
    dff_w_3_0_2_1 : entity work.dff_12bit port map (clk => clk, d => "000000101011", en => en_param, q => w_3_0_2_1); --  +43
    dff_w_3_0_2_2 : entity work.dff_12bit port map (clk => clk, d => "000000011010", en => en_param, q => w_3_0_2_2); --  +26
    -- out_ch=3, in_ch=1
    dff_w_3_1_0_0 : entity work.dff_12bit port map (clk => clk, d => "111111111101", en => en_param, q => w_3_1_0_0); --   -3
    dff_w_3_1_0_1 : entity work.dff_12bit port map (clk => clk, d => "000000010100", en => en_param, q => w_3_1_0_1); --  +20
    dff_w_3_1_0_2 : entity work.dff_12bit port map (clk => clk, d => "000000001110", en => en_param, q => w_3_1_0_2); --  +14
    dff_w_3_1_1_0 : entity work.dff_12bit port map (clk => clk, d => "000000101001", en => en_param, q => w_3_1_1_0); --  +41
    dff_w_3_1_1_1 : entity work.dff_12bit port map (clk => clk, d => "000000001110", en => en_param, q => w_3_1_1_1); --  +14
    dff_w_3_1_1_2 : entity work.dff_12bit port map (clk => clk, d => "111111111101", en => en_param, q => w_3_1_1_2); --   -3
    dff_w_3_1_2_0 : entity work.dff_12bit port map (clk => clk, d => "111111011000", en => en_param, q => w_3_1_2_0); --  -40
    dff_w_3_1_2_1 : entity work.dff_12bit port map (clk => clk, d => "111111110000", en => en_param, q => w_3_1_2_1); --  -16
    dff_w_3_1_2_2 : entity work.dff_12bit port map (clk => clk, d => "111111101110", en => en_param, q => w_3_1_2_2); --  -18
    -- out_ch=3, in_ch=2
    dff_w_3_2_0_0 : entity work.dff_12bit port map (clk => clk, d => "111111100010", en => en_param, q => w_3_2_0_0); --  -30
    dff_w_3_2_0_1 : entity work.dff_12bit port map (clk => clk, d => "000000000101", en => en_param, q => w_3_2_0_1); --   +5
    dff_w_3_2_0_2 : entity work.dff_12bit port map (clk => clk, d => "000000010100", en => en_param, q => w_3_2_0_2); --  +20
    dff_w_3_2_1_0 : entity work.dff_12bit port map (clk => clk, d => "000000110001", en => en_param, q => w_3_2_1_0); --  +49
    dff_w_3_2_1_1 : entity work.dff_12bit port map (clk => clk, d => "000000110000", en => en_param, q => w_3_2_1_1); --  +48
    dff_w_3_2_1_2 : entity work.dff_12bit port map (clk => clk, d => "111111111001", en => en_param, q => w_3_2_1_2); --   -7
    dff_w_3_2_2_0 : entity work.dff_12bit port map (clk => clk, d => "111111100010", en => en_param, q => w_3_2_2_0); --  -30
    dff_w_3_2_2_1 : entity work.dff_12bit port map (clk => clk, d => "111111001111", en => en_param, q => w_3_2_2_1); --  -49
    dff_w_3_2_2_2 : entity work.dff_12bit port map (clk => clk, d => "111111010110", en => en_param, q => w_3_2_2_2); --  -42
    -- out_ch=3, in_ch=3
    dff_w_3_3_0_0 : entity work.dff_12bit port map (clk => clk, d => "000000110111", en => en_param, q => w_3_3_0_0); --  +55
    dff_w_3_3_0_1 : entity work.dff_12bit port map (clk => clk, d => "111111011011", en => en_param, q => w_3_3_0_1); --  -37
    dff_w_3_3_0_2 : entity work.dff_12bit port map (clk => clk, d => "111111011101", en => en_param, q => w_3_3_0_2); --  -35
    dff_w_3_3_1_0 : entity work.dff_12bit port map (clk => clk, d => "000000010010", en => en_param, q => w_3_3_1_0); --  +18
    dff_w_3_3_1_1 : entity work.dff_12bit port map (clk => clk, d => "000001010110", en => en_param, q => w_3_3_1_1); --  +86
    dff_w_3_3_1_2 : entity work.dff_12bit port map (clk => clk, d => "000000010100", en => en_param, q => w_3_3_1_2); --  +20
    dff_w_3_3_2_0 : entity work.dff_12bit port map (clk => clk, d => "000000000111", en => en_param, q => w_3_3_2_0); --   +7
    dff_w_3_3_2_1 : entity work.dff_12bit port map (clk => clk, d => "111110100001", en => en_param, q => w_3_3_2_1); --  -95
    dff_w_3_3_2_2 : entity work.dff_12bit port map (clk => clk, d => "111111011001", en => en_param, q => w_3_3_2_2); --  -39

    -- =========================================================================
    -- layer1.conv1.bias (shape: 4 x dff_12bit, Q5.7)
    -- Source: training/tiny_resnet8/weights_q57/layers/layer1__conv1__bias_q57_bin.txt
    -- =========================================================================
    dff_b_0 : entity work.dff_12bit port map (clk => clk, d => "111111110101", en => en_param, q => b_0); --  -11
    dff_b_1 : entity work.dff_12bit port map (clk => clk, d => "000000010111", en => en_param, q => b_1); --  +23
    dff_b_2 : entity work.dff_12bit port map (clk => clk, d => "000000000010", en => en_param, q => b_2); --   +2
    dff_b_3 : entity work.dff_12bit port map (clk => clk, d => "000000101100", en => en_param, q => b_3); --  +44

    -- =========================================================================
    -- Input feature map registers (4 x reg_map_10x10 = 400 x dff_12bit)
    -- =========================================================================
    in_we0 <= '1' when (in_we = '1' and in_wr_ch = "00") else '0';
    in_we1 <= '1' when (in_we = '1' and in_wr_ch = "01") else '0';
    in_we2 <= '1' when (in_we = '1' and in_wr_ch = "10") else '0';
    in_we3 <= '1' when (in_we = '1' and in_wr_ch = "11") else '0';

    in_map_ch0 : entity work.reg_map_10x10 port map (clk => clk, we => in_we0, wr_row => in_wr_row, wr_col => in_wr_col, d_in => in_data, rd_row => in_row, rd_col => in_col, q_out => in_q0);
    in_map_ch1 : entity work.reg_map_10x10 port map (clk => clk, we => in_we1, wr_row => in_wr_row, wr_col => in_wr_col, d_in => in_data, rd_row => in_row, rd_col => in_col, q_out => in_q1);
    in_map_ch2 : entity work.reg_map_10x10 port map (clk => clk, we => in_we2, wr_row => in_wr_row, wr_col => in_wr_col, d_in => in_data, rd_row => in_row, rd_col => in_col, q_out => in_q2);
    in_map_ch3 : entity work.reg_map_10x10 port map (clk => clk, we => in_we3, wr_row => in_wr_row, wr_col => in_wr_col, d_in => in_data, rd_row => in_row, rd_col => in_col, q_out => in_q3);

    with in_ch select in_map_q <=
        in_q0 when "00",
        in_q1 when "01",
        in_q2 when "10",
        in_q3 when "11",
        (others => '0') when others;

    -- =========================================================================
    -- Output feature map registers (4 x reg_map_10x10 = 400 x dff_12bit)
    -- =========================================================================
    out_we0 <= '1' when (en_out_reg = '1' and out_ch = "00") else '0';
    out_we1 <= '1' when (en_out_reg = '1' and out_ch = "01") else '0';
    out_we2 <= '1' when (en_out_reg = '1' and out_ch = "10") else '0';
    out_we3 <= '1' when (en_out_reg = '1' and out_ch = "11") else '0';

    out_map_ch0 : entity work.reg_map_10x10 port map (clk => clk, we => out_we0, wr_row => out_row, wr_col => out_col, d_in => relu_out, rd_row => out_rd_row, rd_col => out_rd_col, q_out => out_q0);
    out_map_ch1 : entity work.reg_map_10x10 port map (clk => clk, we => out_we1, wr_row => out_row, wr_col => out_col, d_in => relu_out, rd_row => out_rd_row, rd_col => out_rd_col, q_out => out_q1);
    out_map_ch2 : entity work.reg_map_10x10 port map (clk => clk, we => out_we2, wr_row => out_row, wr_col => out_col, d_in => relu_out, rd_row => out_rd_row, rd_col => out_rd_col, q_out => out_q2);
    out_map_ch3 : entity work.reg_map_10x10 port map (clk => clk, we => out_we3, wr_row => out_row, wr_col => out_col, d_in => relu_out, rd_row => out_rd_row, rd_col => out_rd_col, q_out => out_q3);

    with out_rd_ch select out_data <=
        out_q0 when "00",
        out_q1 when "01",
        out_q2 when "10",
        out_q3 when "11",
        (others => '0') when others;

    -- =========================================================================
    -- Operand selection (pixel with zero-padding, weight, bias)
    -- =========================================================================
    sel_pixel <= (others => '0') when in_pad_zero = '1' else in_map_q;

    w_sel_key <= std_logic_vector(out_ch) & std_logic_vector(in_ch) & std_logic_vector(k_row) & std_logic_vector(k_col);

    with w_sel_key select sel_weight <=
        w_0_0_0_0 when "00000000", w_0_0_0_1 when "00000001", w_0_0_0_2 when "00000010",
        w_0_0_1_0 when "00000100", w_0_0_1_1 when "00000101", w_0_0_1_2 when "00000110",
        w_0_0_2_0 when "00001000", w_0_0_2_1 when "00001001", w_0_0_2_2 when "00001010",
        w_0_1_0_0 when "00010000", w_0_1_0_1 when "00010001", w_0_1_0_2 when "00010010",
        w_0_1_1_0 when "00010100", w_0_1_1_1 when "00010101", w_0_1_1_2 when "00010110",
        w_0_1_2_0 when "00011000", w_0_1_2_1 when "00011001", w_0_1_2_2 when "00011010",
        w_0_2_0_0 when "00100000", w_0_2_0_1 when "00100001", w_0_2_0_2 when "00100010",
        w_0_2_1_0 when "00100100", w_0_2_1_1 when "00100101", w_0_2_1_2 when "00100110",
        w_0_2_2_0 when "00101000", w_0_2_2_1 when "00101001", w_0_2_2_2 when "00101010",
        w_0_3_0_0 when "00110000", w_0_3_0_1 when "00110001", w_0_3_0_2 when "00110010",
        w_0_3_1_0 when "00110100", w_0_3_1_1 when "00110101", w_0_3_1_2 when "00110110",
        w_0_3_2_0 when "00111000", w_0_3_2_1 when "00111001", w_0_3_2_2 when "00111010",
        w_1_0_0_0 when "01000000", w_1_0_0_1 when "01000001", w_1_0_0_2 when "01000010",
        w_1_0_1_0 when "01000100", w_1_0_1_1 when "01000101", w_1_0_1_2 when "01000110",
        w_1_0_2_0 when "01001000", w_1_0_2_1 when "01001001", w_1_0_2_2 when "01001010",
        w_1_1_0_0 when "01010000", w_1_1_0_1 when "01010001", w_1_1_0_2 when "01010010",
        w_1_1_1_0 when "01010100", w_1_1_1_1 when "01010101", w_1_1_1_2 when "01010110",
        w_1_1_2_0 when "01011000", w_1_1_2_1 when "01011001", w_1_1_2_2 when "01011010",
        w_1_2_0_0 when "01100000", w_1_2_0_1 when "01100001", w_1_2_0_2 when "01100010",
        w_1_2_1_0 when "01100100", w_1_2_1_1 when "01100101", w_1_2_1_2 when "01100110",
        w_1_2_2_0 when "01101000", w_1_2_2_1 when "01101001", w_1_2_2_2 when "01101010",
        w_1_3_0_0 when "01110000", w_1_3_0_1 when "01110001", w_1_3_0_2 when "01110010",
        w_1_3_1_0 when "01110100", w_1_3_1_1 when "01110101", w_1_3_1_2 when "01110110",
        w_1_3_2_0 when "01111000", w_1_3_2_1 when "01111001", w_1_3_2_2 when "01111010",
        w_2_0_0_0 when "10000000", w_2_0_0_1 when "10000001", w_2_0_0_2 when "10000010",
        w_2_0_1_0 when "10000100", w_2_0_1_1 when "10000101", w_2_0_1_2 when "10000110",
        w_2_0_2_0 when "10001000", w_2_0_2_1 when "10001001", w_2_0_2_2 when "10001010",
        w_2_1_0_0 when "10010000", w_2_1_0_1 when "10010001", w_2_1_0_2 when "10010010",
        w_2_1_1_0 when "10010100", w_2_1_1_1 when "10010101", w_2_1_1_2 when "10010110",
        w_2_1_2_0 when "10011000", w_2_1_2_1 when "10011001", w_2_1_2_2 when "10011010",
        w_2_2_0_0 when "10100000", w_2_2_0_1 when "10100001", w_2_2_0_2 when "10100010",
        w_2_2_1_0 when "10100100", w_2_2_1_1 when "10100101", w_2_2_1_2 when "10100110",
        w_2_2_2_0 when "10101000", w_2_2_2_1 when "10101001", w_2_2_2_2 when "10101010",
        w_2_3_0_0 when "10110000", w_2_3_0_1 when "10110001", w_2_3_0_2 when "10110010",
        w_2_3_1_0 when "10110100", w_2_3_1_1 when "10110101", w_2_3_1_2 when "10110110",
        w_2_3_2_0 when "10111000", w_2_3_2_1 when "10111001", w_2_3_2_2 when "10111010",
        w_3_0_0_0 when "11000000", w_3_0_0_1 when "11000001", w_3_0_0_2 when "11000010",
        w_3_0_1_0 when "11000100", w_3_0_1_1 when "11000101", w_3_0_1_2 when "11000110",
        w_3_0_2_0 when "11001000", w_3_0_2_1 when "11001001", w_3_0_2_2 when "11001010",
        w_3_1_0_0 when "11010000", w_3_1_0_1 when "11010001", w_3_1_0_2 when "11010010",
        w_3_1_1_0 when "11010100", w_3_1_1_1 when "11010101", w_3_1_1_2 when "11010110",
        w_3_1_2_0 when "11011000", w_3_1_2_1 when "11011001", w_3_1_2_2 when "11011010",
        w_3_2_0_0 when "11100000", w_3_2_0_1 when "11100001", w_3_2_0_2 when "11100010",
        w_3_2_1_0 when "11100100", w_3_2_1_1 when "11100101", w_3_2_1_2 when "11100110",
        w_3_2_2_0 when "11101000", w_3_2_2_1 when "11101001", w_3_2_2_2 when "11101010",
        w_3_3_0_0 when "11110000", w_3_3_0_1 when "11110001", w_3_3_0_2 when "11110010",
        w_3_3_1_0 when "11110100", w_3_3_1_1 when "11110101", w_3_3_1_2 when "11110110",
        w_3_3_2_0 when "11111000", w_3_3_2_1 when "11111001", w_3_3_2_2 when "11111010",
        (others => '0') when others;

    with out_ch select sel_bias <=
        b_0 when "00",
        b_1 when "01",
        b_2 when "10",
        b_3 when "11",
        (others => '0') when others;

    -- mac (multiply accumulate)
    mul_inst : entity work.multiplier_12bit
        port map (
            clk   => clk,
            rst_n => rst_n,
            start => mul_start,
            a     => signed(sel_pixel),
            b     => signed(sel_weight),
            prod  => mul_prod,
            done  => mul_done
        );

    rca_inst : entity work.rca_12bit
        port map (
            a        => acc_q,
            b        => std_logic_vector(mul_prod),
            sum      => acc_sum,
            overflow => add_overflow
        );

    acc_d <= sel_bias when acc_load_bias = '1' else acc_sum;

    acc_dff_inst : entity work.dff_12bit
        port map (
            clk => clk,
            d   => acc_d,
            en  => en_acc,
            q   => acc_q
        );

    -- relu
    relu_cmp_inst : entity work.comparator_12bit
        port map (
            a       => acc_q,
            b       => (others => '0'),
            lt_flag => relu_lt_zero
        );

    relu_out <= (others => '0') when relu_lt_zero = '1' else acc_q;

end architecture structural;
