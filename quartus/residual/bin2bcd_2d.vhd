-- Mengubah bilangan biner 0..99 menjadi 2 digit BCD dengan algoritma double dabble.
library ieee;
use ieee.std_logic_1164.all;

entity bin2bcd_2d is
    port (
        bin  : in  std_logic_vector(6 downto 0);
        tens : out std_logic_vector(3 downto 0);
        ones : out std_logic_vector(3 downto 0)
    );
end entity bin2bcd_2d;

architecture rtl of bin2bcd_2d is
    function add3(d : std_logic_vector(3 downto 0)) return std_logic_vector is
    begin
        case d is
            when "0101" => return "1000";
            when "0110" => return "1001";
            when "0111" => return "1010";
            when "1000" => return "1011";
            when "1001" => return "1100";
            when others => return d;
        end case;
    end function;
begin
    process (bin)
        variable sh : std_logic_vector(14 downto 0);
    begin
        sh := "00000000" & bin;
        for k in 0 to 6 loop
            sh(14 downto 11) := add3(sh(14 downto 11));
            sh(10 downto 7)  := add3(sh(10 downto 7));
            sh := sh(13 downto 0) & '0';
        end loop;
        tens <= sh(14 downto 11);
        ones <= sh(10 downto 7);
    end process;
end architecture rtl;
