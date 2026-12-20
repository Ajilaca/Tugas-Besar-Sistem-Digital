library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- still wrong, later fixed
entity residual3_datapath is
    port (
        clk   : in  std_logic;
        rst_n : in  std_logic;
        start : in  std_logic;

        -- input (4 x 10 x 10 Q5.7)
        in_we         : in  std_logic;
        in_wr_ch      : in  unsigned(1 downto 0); -- 0..3
        in_wr_row     : in  unsigned(3 downto 0); -- 0..9
        in_wr_col     : in  unsigned(3 downto 0); -- 0..9
        in_data       : in  std_logic_vector(11 downto 0);

        -- output (4 x 10 x 10 Q5.7)
        out_rd_ch     : in  unsigned(1 downto 0); -- 0..3
        out_rd_row    : in  unsigned(3 downto 0); -- 0..9
        out_rd_col    : in  unsigned(3 downto 0); -- 0..9
        out_data      : out std_logic_vector(11 downto 0)
    );
end entity residual3_datapath;

architecture structural of residual3_datapath is
    signal acc_q        : std_logic_vector(11 downto 0);
    signal acc_sum        : std_logic_vector(11 downto 0);
    signal add_overflow : std_logic;
begin

    layer1_conv1_datapath : entity work.layer1_conv1_datapath port map (clk => clk, d => "000000000100", en => en_param, q => w_0_0_0_0); 
    layer1_conv1_fsm : entity work.layer1_conv1_fsm port map (clk => clk, d => "000000000100", en => en_param, q => w_0_0_0_0); 

    layer1_conv2_datapath : entity work.layer1_conv2_datapath port map (clk => clk, d => "000000000100", en => en_param, q => w_0_0_0_0); 
    layer1_conv2_fsm : entity work.layer1_conv2_fsm port map (clk => clk, d => "000000000100", en => en_param, q => w_0_0_0_0); 
    
    -- later fixed for residual connection for every element
    rca_inst : entity work.rca_12bit
        port map (
            a        => in_data,
            b        => w_0_0_0,
            sum      => acc_sum,
            overflow => add_overflow
        );

    -- relu
    relu_cmp_inst : entity work.comparator_12bit
        port map (
            a       => acc_q,
            b       => (others => '0'),
            lt_flag => relu_lt_zero
        );

    out_data <= (others => '0') when relu_lt_zero = '1' else acc_q;

end architecture structural;