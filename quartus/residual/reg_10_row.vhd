library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- 10 x dff_12bit (one row)
entity reg_10_row is
    port (
        clk    : in  std_logic;
        we     : in  std_logic;
        wr_col : in  unsigned(3 downto 0);
        d_in   : in  std_logic_vector(11 downto 0);
        rd_col : in  unsigned(3 downto 0);
        q_out  : out std_logic_vector(11 downto 0)
    );
end entity reg_10_row;

architecture structural of reg_10_row is
    signal en0, en1, en2, en3, en4, en5, en6, en7, en8, en9 : std_logic;
    signal q0, q1, q2, q3, q4, q5, q6, q7, q8, q9 : std_logic_vector(11 downto 0);
begin
    en0 <= '1' when (we = '1' and wr_col = "0000") else '0';
    en1 <= '1' when (we = '1' and wr_col = "0001") else '0';
    en2 <= '1' when (we = '1' and wr_col = "0010") else '0';
    en3 <= '1' when (we = '1' and wr_col = "0011") else '0';
    en4 <= '1' when (we = '1' and wr_col = "0100") else '0';
    en5 <= '1' when (we = '1' and wr_col = "0101") else '0';
    en6 <= '1' when (we = '1' and wr_col = "0110") else '0';
    en7 <= '1' when (we = '1' and wr_col = "0111") else '0';
    en8 <= '1' when (we = '1' and wr_col = "1000") else '0';
    en9 <= '1' when (we = '1' and wr_col = "1001") else '0';

    dff_0 : entity work.dff_12bit port map (clk => clk, d => d_in, en => en0, q => q0);
    dff_1 : entity work.dff_12bit port map (clk => clk, d => d_in, en => en1, q => q1);
    dff_2 : entity work.dff_12bit port map (clk => clk, d => d_in, en => en2, q => q2);
    dff_3 : entity work.dff_12bit port map (clk => clk, d => d_in, en => en3, q => q3);
    dff_4 : entity work.dff_12bit port map (clk => clk, d => d_in, en => en4, q => q4);
    dff_5 : entity work.dff_12bit port map (clk => clk, d => d_in, en => en5, q => q5);
    dff_6 : entity work.dff_12bit port map (clk => clk, d => d_in, en => en6, q => q6);
    dff_7 : entity work.dff_12bit port map (clk => clk, d => d_in, en => en7, q => q7);
    dff_8 : entity work.dff_12bit port map (clk => clk, d => d_in, en => en8, q => q8);
    dff_9 : entity work.dff_12bit port map (clk => clk, d => d_in, en => en9, q => q9);

    with rd_col select q_out <=
        q0 when "0000",
        q1 when "0001",
        q2 when "0010",
        q3 when "0011",
        q4 when "0100",
        q5 when "0101",
        q6 when "0110",
        q7 when "0111",
        q8 when "1000",
        q9 when "1001",
        (others => '0') when others;
end architecture structural;