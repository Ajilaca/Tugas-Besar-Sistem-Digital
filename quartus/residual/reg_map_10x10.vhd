library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- 10 x 10 feature map (100 x dff_12bit) for output image
entity reg_map_10x10 is
    port (
        clk    : in  std_logic;
        we     : in  std_logic;
        wr_row : in  unsigned(3 downto 0);
        wr_col : in  unsigned(3 downto 0);
        d_in   : in  std_logic_vector(11 downto 0);
        rd_row : in  unsigned(3 downto 0);
        rd_col : in  unsigned(3 downto 0);
        q_out  : out std_logic_vector(11 downto 0)
    );
end entity reg_map_10x10;

architecture structural of reg_map_10x10 is
    signal we0, we1, we2, we3, we4, we5, we6, we7, we8, we9 : std_logic;
    signal r0, r1, r2, r3, r4, r5, r6, r7, r8, r9 : std_logic_vector(11 downto 0);
begin
    we0 <= '1' when (we = '1' and wr_row = "0000") else '0';
    we1 <= '1' when (we = '1' and wr_row = "0001") else '0';
    we2 <= '1' when (we = '1' and wr_row = "0010") else '0';
    we3 <= '1' when (we = '1' and wr_row = "0011") else '0';
    we4 <= '1' when (we = '1' and wr_row = "0100") else '0';
    we5 <= '1' when (we = '1' and wr_row = "0101") else '0';
    we6 <= '1' when (we = '1' and wr_row = "0110") else '0';
    we7 <= '1' when (we = '1' and wr_row = "0111") else '0';
    we8 <= '1' when (we = '1' and wr_row = "1000") else '0';
    we9 <= '1' when (we = '1' and wr_row = "1001") else '0';

    row_0 : entity work.reg_row_10 port map (clk => clk, we => we0, wr_col => wr_col, d_in => d_in, rd_col => rd_col, q_out => r0);
    row_1 : entity work.reg_row_10 port map (clk => clk, we => we1, wr_col => wr_col, d_in => d_in, rd_col => rd_col, q_out => r1);
    row_2 : entity work.reg_row_10 port map (clk => clk, we => we2, wr_col => wr_col, d_in => d_in, rd_col => rd_col, q_out => r2);
    row_3 : entity work.reg_row_10 port map (clk => clk, we => we3, wr_col => wr_col, d_in => d_in, rd_col => rd_col, q_out => r3);
    row_4 : entity work.reg_row_10 port map (clk => clk, we => we4, wr_col => wr_col, d_in => d_in, rd_col => rd_col, q_out => r4);
    row_5 : entity work.reg_row_10 port map (clk => clk, we => we5, wr_col => wr_col, d_in => d_in, rd_col => rd_col, q_out => r5);
    row_6 : entity work.reg_row_10 port map (clk => clk, we => we6, wr_col => wr_col, d_in => d_in, rd_col => rd_col, q_out => r6);
    row_7 : entity work.reg_row_10 port map (clk => clk, we => we7, wr_col => wr_col, d_in => d_in, rd_col => rd_col, q_out => r7);
    row_8 : entity work.reg_row_10 port map (clk => clk, we => we8, wr_col => wr_col, d_in => d_in, rd_col => rd_col, q_out => r8);
    row_9 : entity work.reg_row_10 port map (clk => clk, we => we9, wr_col => wr_col, d_in => d_in, rd_col => rd_col, q_out => r9);

    with rd_row select q_out <=
        r0 when "0000",
        r1 when "0001",
        r2 when "0010",
        r3 when "0011",
        r4 when "0100",
        r5 when "0101",
        r6 when "0110",
        r7 when "0111",
        r8 when "1000",
        r9 when "1001",
        (others => '0') when others;
end architecture structural;