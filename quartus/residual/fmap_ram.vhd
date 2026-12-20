-- Bagian 1-8: RAM feature map 2048 x 12 bit (satu port tulis, satu port baca, M4K).
-- Baca sinkron: data alamat raddr keluar 1 clock kemudian.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity fmap_ram is
    port (
        clk   : in  std_logic;
        we    : in  std_logic;
        waddr : in  std_logic_vector(10 downto 0);
        wdata : in  std_logic_vector(11 downto 0);
        raddr : in  std_logic_vector(10 downto 0);
        q     : out std_logic_vector(11 downto 0)
    );
end entity fmap_ram;

architecture rtl of fmap_ram is
    type ram_t is array (0 to 2047) of std_logic_vector(11 downto 0);
    signal ram : ram_t;
begin
    process (clk)
    begin
        if rising_edge(clk) then
            if we = '1' then
                ram(to_integer(unsigned(waddr))) <= wdata;
            end if;
            q <= ram(to_integer(unsigned(raddr)));
        end if;
    end process;
end architecture rtl;
