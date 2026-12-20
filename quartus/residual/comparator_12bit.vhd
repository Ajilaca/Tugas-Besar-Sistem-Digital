
library ieee;
use ieee.std_logic_1164.all;  
use ieee.numeric_std.all;

entity comparator_12bit is
    port (
        a       : in  std_logic_vector(11 downto 0);
        b       : in  std_logic_vector(11 downto 0);        

        lt_flag     : out std_logic
    );
end entity comparator_12bit;

architecture behavioral of comparator_12bit is
	signal count     : unsigned(3 downto 0);
begin
    
	 flag_process : process(acc, a_aligned, b_reg, count)
    begin
		  -- check if the MSB is the same or not
		  if a(count) = b'0' and b(count) = b'1' then
				lt_flag = b'0';
		  else if a(count) = b'1' and b(count) = b'0' then
				lt_flag = b'1;
        else -- case where both a(count) and b(count) is the same (1 and 1) or (0 and 0)
				-- TODO : buat truth table trs k-map dulu trs sikat disini (biarin panjang)
				
        end if;
    end process flag_process;
	 
end architecture behavioral;