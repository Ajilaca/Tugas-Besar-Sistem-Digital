-- Pengali sekuensial shift-and-add bobot 12 bit x piksel 7 bit untuk konvolusi backbone, hasil penuh tanpa pemotongan.
library ieee;
use ieee.std_logic_1164.all;

entity multiplier_12bit is
    port (
        clk   : in  std_logic;
        rst_n : in  std_logic;
        start : in  std_logic;
        a     : in  std_logic_vector(11 downto 0);
        b     : in  std_logic_vector(6 downto 0);
        prod  : out std_logic_vector(18 downto 0);
        done  : out std_logic
    );
end entity multiplier_12bit;

architecture rtl of multiplier_12bit is
    signal a_reg  : std_logic_vector(12 downto 0);
    signal hi     : std_logic_vector(12 downto 0);
    signal lo     : std_logic_vector(6 downto 0);
    signal count  : std_logic_vector(2 downto 0);
    signal busy   : std_logic;

    signal addend   : std_logic_vector(12 downto 0);
    signal next_sum : std_logic_vector(12 downto 0);
    signal count_n  : std_logic_vector(2 downto 0);
    signal last     : std_logic;
begin
    addend <= a_reg when lo(0) = '1' else (others => '0');

    add_u : entity work.rca_n generic map (N => 13)
        port map (a => hi, b => addend, cin => '0', sum => next_sum, cout => open, overflow => open);
    inc_u : entity work.rca_n generic map (N => 3)
        port map (a => count, b => "000", cin => '1', sum => count_n, cout => open, overflow => open);

    last <= '1' when count = "110" else '0';

    seq_proc : process (clk, rst_n)
    begin
        if rst_n = '0' then
            a_reg <= (others => '0'); hi <= (others => '0'); lo <= (others => '0');
            count <= (others => '0'); busy <= '0'; done <= '0';
        elsif rising_edge(clk) then
            done <= '0';
            if start = '1' and busy = '0' then
                a_reg <= a(11) & a;
                hi    <= (others => '0');
                lo    <= b;
                count <= (others => '0');
                busy  <= '1';
            elsif busy = '1' then
                hi <= next_sum(12) & next_sum(12 downto 1);
                lo <= next_sum(0) & lo(6 downto 1);
                if last = '1' then
                    busy <= '0';
                    done <= '1';
                else
                    count <= count_n;
                end if;
            end if;
        end if;
    end process seq_proc;

    prod <= hi(11 downto 0) & lo;
end architecture rtl;
