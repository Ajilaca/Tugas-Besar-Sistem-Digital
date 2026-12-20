-- Pengganti debug_probe.vhd untuk simulasi ModelSim: entity sama, tidak melakukan apa-apa.
library ieee;
use ieee.std_logic_1164.all;

entity debug_probe is
    port (probe : in std_logic_vector(136 downto 0));
end entity debug_probe;

architecture sim of debug_probe is
begin
end architecture sim;
