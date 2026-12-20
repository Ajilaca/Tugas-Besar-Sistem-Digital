-- Mengecek apakah gambar 10x10 sama persis dengan salah satu dari 30 sampel uji.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.head_const_pkg.all;

entity sample_match is
    port (
        image : in  std_logic_vector(99 downto 0);
        found : out std_logic;
        idx   : out std_logic_vector(4 downto 0)
    );
end entity sample_match;

architecture rtl of sample_match is
begin
    process (image)
        variable f : std_logic;
        variable k : integer range 0 to 31;
    begin
        f := '0';
        k := 0;
        for n in N_SAMPLES - 1 downto 0 loop
            if image = IMG_ROM(n) then
                f := '1';
                k := n;
            end if;
        end loop;
        found <= f;
        idx   <= std_logic_vector(to_unsigned(k, 5));
    end process;
end architecture rtl;
