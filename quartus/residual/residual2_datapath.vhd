library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity residual_datapath is
    port (
        clk   : in  std_logic;
        rst_n : in  std_logic;
        start : in  std_logic;
        a     : in  signed(11 downto 0); -- Q4.7 multiplicand
        b     : in  signed(11 downto 0); -- Q4.7 multiplier
        prod  : out signed(11 downto 0); -- Q4.7 product
        done  : out std_logic
    );
end entity residual_datapath;