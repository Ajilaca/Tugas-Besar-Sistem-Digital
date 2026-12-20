-- Multiplexer 2:1 selebar 12 bit.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mux_12bit is
    port (
        sel : in  std_logic;
        a  : in  std_logic_vector(11 downto 0);
        b   : in  std_logic_vector(11 downto 0);

        o     : out std_logic_vector(11 downto 0)
    );
end entity mux_12bit;

architecture behavioral of mux is

begin

    o <= a when sel = '0' else b;

end architecture behavioral;
