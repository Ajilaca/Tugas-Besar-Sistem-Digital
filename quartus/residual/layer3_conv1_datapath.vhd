library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity convolution3_datapath is
    port (
        clk   : in  std_logic;
        rst_n : in  std_logic;
        start : in  std_logic;
        a_reg     : in  std_logic_vector(11 downto 0); 
        b_reg     : in std_logic_vector(11 downto 0); 
		  target_dff : out std_logic_vector(11 downto 0);
		  
        done  : out std_logic
    );
end entity convolution3_datapath;

architecture behavioral of convolution3_datapath is

    signal a : signed(11 downto 0);
    signal b : signed(11 downto 0);
	 signal prod : signed(11 downto 0);
	 
begin
	
	 
	

end behavioral;