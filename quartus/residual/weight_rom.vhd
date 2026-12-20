-- Bagian 1-8: ROM bobot + bias konvolusi (4888 x 12 bit, isi dari backbone_const_pkg).
-- Baca sinkron (alamat diambil di tepi clock, data keluar 1 clock kemudian), sehingga Quartus
-- menempatkannya di blok memori M4K, bukan di logic element.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.backbone_const_pkg.all;

entity weight_rom is
    port (
        clk  : in  std_logic;
        addr : in  std_logic_vector(12 downto 0);
        q    : out std_logic_vector(11 downto 0)
    );
end entity weight_rom;

architecture rtl of weight_rom is
begin
    process (clk)
    begin
        if rising_edge(clk) then
            q <= W_ROM(to_integer(unsigned(addr)));
        end if;
    end process;
end architecture rtl;
