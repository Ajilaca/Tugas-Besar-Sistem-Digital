-- convolution1_datapath.vhd
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity convolution1_datapath is
    port (
        clk           : in  std_logic;
        rst_n         : in  std_logic;

        -- input image with row, col and enable
        in_we         : in  std_logic;
        in_wr_row     : in  unsigned(3 downto 0); -- 0..9
        in_wr_col     : in  unsigned(3 downto 0); -- 0..9
        in_data       : in  std_logic_vector(11 downto 0);

        -- control signals for fsm
        en_param      : in  std_logic;
        out_ch        : in  unsigned(1 downto 0); -- 0..3
        out_row       : in  unsigned(3 downto 0); -- 0..9
        out_col       : in  unsigned(3 downto 0); -- 0..9
        k_row         : in  unsigned(1 downto 0); -- 0..2
        k_col         : in  unsigned(1 downto 0); -- 0..2
        in_row        : in  unsigned(3 downto 0); -- 0..9
        in_col        : in  unsigned(3 downto 0); -- 0..9
        in_pad_zero   : in  std_logic;
        mul_start     : in  std_logic;
        acc_load_bias : in  std_logic;
        en_acc        : in  std_logic;
        en_out_reg    : in  std_logic;

        mul_done      : out std_logic;
        add_overflow  : out std_logic;

        -- output signals (for dffs)
        out_rd_ch     : in  unsigned(1 downto 0); -- 0..3
        out_rd_row    : in  unsigned(3 downto 0); -- 0..9
        out_rd_col    : in  unsigned(3 downto 0); -- 0..9
        out_data      : out std_logic_vector(11 downto 0)
    );
end entity convolution1_datapath;

architecture structural of convolution1_datapath is

	 -- weights instantiation
    signal w_0_0_0, w_0_0_1, w_0_0_2 : std_logic_vector(11 downto 0);
    signal w_0_1_0, w_0_1_1, w_0_1_2 : std_logic_vector(11 downto 0);
    signal w_0_2_0, w_0_2_1, w_0_2_2 : std_logic_vector(11 downto 0);

    signal w_1_0_0, w_1_0_1, w_1_0_2 : std_logic_vector(11 downto 0);
    signal w_1_1_0, w_1_1_1, w_1_1_2 : std_logic_vector(11 downto 0);
    signal w_1_2_0, w_1_2_1, w_1_2_2 : std_logic_vector(11 downto 0);

    signal w_2_0_0, w_2_0_1, w_2_0_2 : std_logic_vector(11 downto 0);
    signal w_2_1_0, w_2_1_1, w_2_1_2 : std_logic_vector(11 downto 0);
    signal w_2_2_0, w_2_2_1, w_2_2_2 : std_logic_vector(11 downto 0);

    signal w_3_0_0, w_3_0_1, w_3_0_2 : std_logic_vector(11 downto 0);
    signal w_3_1_0, w_3_1_1, w_3_1_2 : std_logic_vector(11 downto 0);
    signal w_3_2_0, w_3_2_1, w_3_2_2 : std_logic_vector(11 downto 0);

    -- bias instantiations
    signal b_0, b_1, b_2, b_3 : std_logic_vector(11 downto 0);

    -- input & output 
    signal in_map_q                    : std_logic_vector(11 downto 0);
    signal out_we0, out_we1, out_we2, out_we3 : std_logic;
    signal out_q0, out_q1, out_q2, out_q3     : std_logic_vector(11 downto 0);

    -- weight mux select key 
    signal w_sel_key    : std_logic_vector(5 downto 0);

    -- signals for selecting bias and weight and pixel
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

    -- filter 0
    dff_w_0_0_0 : entity work.dff_12bit port map (clk => clk, d => "000000001100", en => en_param, q => w_0_0_0); --  +12
    dff_w_0_0_1 : entity work.dff_12bit port map (clk => clk, d => "111111110010", en => en_param, q => w_0_0_1); --  -14
    dff_w_0_0_2 : entity work.dff_12bit port map (clk => clk, d => "111111111110", en => en_param, q => w_0_0_2); --   -2
    dff_w_0_1_0 : entity work.dff_12bit port map (clk => clk, d => "111111001101", en => en_param, q => w_0_1_0); --  -51
    dff_w_0_1_1 : entity work.dff_12bit port map (clk => clk, d => "111111000100", en => en_param, q => w_0_1_1); --  -60
    dff_w_0_1_2 : entity work.dff_12bit port map (clk => clk, d => "111111001110", en => en_param, q => w_0_1_2); --  -50
    dff_w_0_2_0 : entity work.dff_12bit port map (clk => clk, d => "000010110110", en => en_param, q => w_0_2_0); -- +182
    dff_w_0_2_1 : entity work.dff_12bit port map (clk => clk, d => "000001110001", en => en_param, q => w_0_2_1); -- +113
    dff_w_0_2_2 : entity work.dff_12bit port map (clk => clk, d => "111111110100", en => en_param, q => w_0_2_2); --  -12

    -- filter 1
    dff_w_1_0_0 : entity work.dff_12bit port map (clk => clk, d => "111100111001", en => en_param, q => w_1_0_0); -- -199
    dff_w_1_0_1 : entity work.dff_12bit port map (clk => clk, d => "111111101010", en => en_param, q => w_1_0_1); --  -22
    dff_w_1_0_2 : entity work.dff_12bit port map (clk => clk, d => "111111011000", en => en_param, q => w_1_0_2); --  -40
    dff_w_1_1_0 : entity work.dff_12bit port map (clk => clk, d => "111011111010", en => en_param, q => w_1_1_0); -- -262
    dff_w_1_1_1 : entity work.dff_12bit port map (clk => clk, d => "111111110010", en => en_param, q => w_1_1_1); --  -14
    dff_w_1_1_2 : entity work.dff_12bit port map (clk => clk, d => "000001010010", en => en_param, q => w_1_1_2); --  +82
    dff_w_1_2_0 : entity work.dff_12bit port map (clk => clk, d => "111110111101", en => en_param, q => w_1_2_0); --  -67
    dff_w_1_2_1 : entity work.dff_12bit port map (clk => clk, d => "000001000110", en => en_param, q => w_1_2_1); --  +70
    dff_w_1_2_2 : entity work.dff_12bit port map (clk => clk, d => "111110101010", en => en_param, q => w_1_2_2); --  -86

    -- filter 2
    dff_w_2_0_0 : entity work.dff_12bit port map (clk => clk, d => "000000000011", en => en_param, q => w_2_0_0); --   +3
    dff_w_2_0_1 : entity work.dff_12bit port map (clk => clk, d => "000000100110", en => en_param, q => w_2_0_1); --  +38
    dff_w_2_0_2 : entity work.dff_12bit port map (clk => clk, d => "111111110000", en => en_param, q => w_2_0_2); --  -16
    dff_w_2_1_0 : entity work.dff_12bit port map (clk => clk, d => "000010111111", en => en_param, q => w_2_1_0); -- +191
    dff_w_2_1_1 : entity work.dff_12bit port map (clk => clk, d => "111110110100", en => en_param, q => w_2_1_1); --  -76
    dff_w_2_1_2 : entity work.dff_12bit port map (clk => clk, d => "000000110010", en => en_param, q => w_2_1_2); --  +50
    dff_w_2_2_0 : entity work.dff_12bit port map (clk => clk, d => "111111101000", en => en_param, q => w_2_2_0); --  -24
    dff_w_2_2_1 : entity work.dff_12bit port map (clk => clk, d => "111101101100", en => en_param, q => w_2_2_1); -- -148
    dff_w_2_2_2 : entity work.dff_12bit port map (clk => clk, d => "111111101001", en => en_param, q => w_2_2_2); --  -23

    -- filter 3
    dff_w_3_0_0 : entity work.dff_12bit port map (clk => clk, d => "000000011001", en => en_param, q => w_3_0_0); --  +25
    dff_w_3_0_1 : entity work.dff_12bit port map (clk => clk, d => "111111111110", en => en_param, q => w_3_0_1); --   -2
    dff_w_3_0_2 : entity work.dff_12bit port map (clk => clk, d => "000000000110", en => en_param, q => w_3_0_2); --   +6
    dff_w_3_1_0 : entity work.dff_12bit port map (clk => clk, d => "000010100000", en => en_param, q => w_3_1_0); -- +160
    dff_w_3_1_1 : entity work.dff_12bit port map (clk => clk, d => "111110100011", en => en_param, q => w_3_1_1); --  -93
    dff_w_3_1_2 : entity work.dff_12bit port map (clk => clk, d => "111101101111", en => en_param, q => w_3_1_2); -- -145
    dff_w_3_2_0 : entity work.dff_12bit port map (clk => clk, d => "111111100000", en => en_param, q => w_3_2_0); --  -32
    dff_w_3_2_1 : entity work.dff_12bit port map (clk => clk, d => "000010101101", en => en_param, q => w_3_2_1); -- +173
    dff_w_3_2_2 : entity work.dff_12bit port map (clk => clk, d => "111111000100", en => en_param, q => w_3_2_2); --  -60

	 -- bias
    dff_b_0 : entity work.dff_12bit port map (clk => clk, d => "000000101011", en => en_param, q => b_0); -- +43
    dff_b_1 : entity work.dff_12bit port map (clk => clk, d => "000000110001", en => en_param, q => b_1); -- +49
    dff_b_2 : entity work.dff_12bit port map (clk => clk, d => "000000010010", en => en_param, q => b_2); -- +18
    dff_b_3 : entity work.dff_12bit port map (clk => clk, d => "111111111110", en => en_param, q => b_3); --  -2

	 -- input feature map into register 10x10
    in_map_inst : entity work.reg_map_10x10
        port map (
            clk    => clk,
            we     => in_we,
            wr_row => in_wr_row,
            wr_col => in_wr_col,
            d_in   => in_data,
            rd_row => in_row,
            rd_col => in_col,
            q_out  => in_map_q
        );

    
	 -- output feature map into register 4x10x10
    out_we0 <= '1' when (en_out_reg = '1' and out_ch = "00") else '0';
    out_we1 <= '1' when (en_out_reg = '1' and out_ch = "01") else '0';
    out_we2 <= '1' when (en_out_reg = '1' and out_ch = "10") else '0';
    out_we3 <= '1' when (en_out_reg = '1' and out_ch = "11") else '0';

    out_map_ch0 : entity work.reg_map_10x10
        port map (clk => clk, we => out_we0, wr_row => out_row, wr_col => out_col, d_in => relu_out, rd_row => out_rd_row, rd_col => out_rd_col, q_out => out_q0);
    out_map_ch1 : entity work.reg_map_10x10
        port map (clk => clk, we => out_we1, wr_row => out_row, wr_col => out_col, d_in => relu_out, rd_row => out_rd_row, rd_col => out_rd_col, q_out => out_q1);
    out_map_ch2 : entity work.reg_map_10x10
        port map (clk => clk, we => out_we2, wr_row => out_row, wr_col => out_col, d_in => relu_out, rd_row => out_rd_row, rd_col => out_rd_col, q_out => out_q2);
    out_map_ch3 : entity work.reg_map_10x10
        port map (clk => clk, we => out_we3, wr_row => out_row, wr_col => out_col, d_in => relu_out, rd_row => out_rd_row, rd_col => out_rd_col, q_out => out_q3);

    with out_rd_ch select out_data <=
        out_q0 when "00",
        out_q1 when "01",
        out_q2 when "10",
        out_q3 when "11",
        (others => '0') when others;

    
    -- selecting pixel and params 
    sel_pixel <= (others => '0') when in_pad_zero = '1' else in_map_q;

    w_sel_key <= std_logic_vector(out_ch) & std_logic_vector(k_row) & std_logic_vector(k_col);

    with w_sel_key select sel_weight <=
        w_0_0_0 when "000000", w_0_0_1 when "000001", w_0_0_2 when "000010",
        w_0_1_0 when "000100", w_0_1_1 when "000101", w_0_1_2 when "000110",
        w_0_2_0 when "001000", w_0_2_1 when "001001", w_0_2_2 when "001010",

        w_1_0_0 when "010000", w_1_0_1 when "010001", w_1_0_2 when "010010",
        w_1_1_0 when "010100", w_1_1_1 when "010101", w_1_1_2 when "010110",
        w_1_2_0 when "011000", w_1_2_1 when "011001", w_1_2_2 when "011010",

        w_2_0_0 when "100000", w_2_0_1 when "100001", w_2_0_2 when "100010",
        w_2_1_0 when "100100", w_2_1_1 when "100101", w_2_1_2 when "100110",
        w_2_2_0 when "101000", w_2_2_1 when "101001", w_2_2_2 when "101010",

        w_3_0_0 when "110000", w_3_0_1 when "110001", w_3_0_2 when "110010",
        w_3_1_0 when "110100", w_3_1_1 when "110101", w_3_1_2 when "110110",
        w_3_2_0 when "111000", w_3_2_1 when "111001", w_3_2_2 when "111010",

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

	 -- rca (ripple carry adder)
    rca_inst : entity work.rca_12bit
        port map (
            a        => acc_q,
            b        => std_logic_vector(mul_prod),
            sum      => acc_sum,
            overflow => add_overflow
        );

    acc_d <= sel_bias when acc_load_bias = '1' else acc_sum;

	 -- accumulator
    acc_dff_inst : entity work.dff_12bit
        port map (
            clk => clk,
            d   => acc_d,
            en  => en_acc,
            q   => acc_q
        );

	 -- comparator for relu
    relu_cmp_inst : entity work.comparator_12bit
        port map (
            a       => acc_q,
            b       => (others => '0'),
            lt_flag => relu_lt_zero
        );

    relu_out <= (others => '0') when relu_lt_zero = '1' else acc_q;

end architecture structural;