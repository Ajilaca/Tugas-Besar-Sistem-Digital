-- Decoder 7-segment aktif rendah untuk HEX di board DE1.
library ieee;
use ieee.std_logic_1164.all;

entity seg7_dec is
    port (
        d     : in  std_logic_vector(3 downto 0);
        blank : in  std_logic;
        seg   : out std_logic_vector(6 downto 0)
    );
end entity seg7_dec;

architecture rtl of seg7_dec is
    signal s : std_logic_vector(6 downto 0);
begin
    with d select s <=
        "0111111" when "0000",
        "0000110" when "0001",
        "1011011" when "0010",
        "1001111" when "0011",
        "1100110" when "0100",
        "1101101" when "0101",
        "1111101" when "0110",
        "0000111" when "0111",
        "1111111" when "1000",
        "1101111" when "1001",
        "1000000" when others;
    seg <= (others => '1') when blank = '1' else not s;
end architecture rtl;
