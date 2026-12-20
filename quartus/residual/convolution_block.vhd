-- Kerangka entity blok konvolusi dari branch feat/res, belum berisi dan tidak dipakai di desain board.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity convolution_block is
    port (
        clk   : in  std_logic;
        rst_n : in  std_logic;
        start : in  std_logic;
        a     : in  signed(11 downto 0);
        b     : in  signed(11 downto 0);
        prod  : out signed(11 downto 0);
        done  : out std_logic
    );
end entity convolution_block;
