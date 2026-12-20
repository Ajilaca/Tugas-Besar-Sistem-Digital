library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- formula : $$\text{LT} = (a_{11}\,\overline{b_{11}}) + \sum_{i=0}^{10} \left( \overline{a_i}\,b_i \prod_{j=i+1}^{11} E_j \right)$$

entity comparator_12bit is
    port (
        a       : in  std_logic_vector(11 downto 0);
        b       : in  std_logic_vector(11 downto 0);
        lt_flag : out std_logic
    );
end entity comparator_12bit;

architecture rtl of comparator_12bit is
    signal e : std_logic_vector(11 downto 1); -- for storing the e values
begin
    e(11) <= not (a(11) xor b(11));
    e(10) <= not (a(10) xor b(10));
    e(9)  <= not (a(9)  xor b(9));
    e(8)  <= not (a(8)  xor b(8));
    e(7)  <= not (a(7)  xor b(7));
    e(6)  <= not (a(6)  xor b(6));
    e(5)  <= not (a(5)  xor b(5));
    e(4)  <= not (a(4)  xor b(4));
    e(3)  <= not (a(3)  xor b(3));
    e(2)  <= not (a(2)  xor b(2));
    e(1)  <= not (a(1)  xor b(1));

	 -- expand the lt_flag
    lt_flag <=
           (a(11) and (not b(11)))
        or (e(11) and (not a(10)) and b(10))
        or (e(11) and e(10) and (not a(9)) and b(9))
        or (e(11) and e(10) and e(9) and (not a(8)) and b(8))
        or (e(11) and e(10) and e(9) and e(8) and (not a(7)) and b(7))
        or (e(11) and e(10) and e(9) and e(8) and e(7) and (not a(6)) and b(6))
        or (e(11) and e(10) and e(9) and e(8) and e(7) and e(6) and (not a(5)) and b(5))
        or (e(11) and e(10) and e(9) and e(8) and e(7) and e(6) and e(5) and (not a(4)) and b(4))
        or (e(11) and e(10) and e(9) and e(8) and e(7) and e(6) and e(5) and e(4) and (not a(3)) and b(3))
        or (e(11) and e(10) and e(9) and e(8) and e(7) and e(6) and e(5) and e(4) and e(3) and (not a(2)) and b(2))
        or (e(11) and e(10) and e(9) and e(8) and e(7) and e(6) and e(5) and e(4) and e(3) and e(2) and (not a(1)) and b(1))
        or (e(11) and e(10) and e(9) and e(8) and e(7) and e(6) and e(5) and e(4) and e(3) and e(2) and e(1) and (not a(0)) and b(0));

end architecture rtl;