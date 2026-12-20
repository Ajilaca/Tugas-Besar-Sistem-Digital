-- Kerangka top module dari branch feat/res, belum berisi dan tidak dipakai di desain board.
library ieee;
use ieee.std_logic_1164.all;

entity top_module is
    port (
        rst      : in  std_logic;
        start    : in  std_logic;
        clk      : in std_logic;
    );
end entity top_module;
