-- Ripple carry adder 12 bit dari full_adder dengan flag overflow.
library ieee;
use ieee.std_logic_1164.all;

entity rca_12bit is
    port (
        a        : in  std_logic_vector(11 downto 0);
        b        : in  std_logic_vector(11 downto 0);
        sum      : out std_logic_vector(11 downto 0);
        overflow : out std_logic
    );
end entity rca_12bit;

architecture structural of rca_12bit is
    signal c : std_logic_vector(12 downto 0);
begin
    c(0) <= '0';

    adder_chain : for i in 0 to 11 generate
        fa_inst : entity work.full_adder
            port map (
                a    => a(i),
                b    => b(i),
                cin  => c(i),
                sum  => sum(i),
                cout => c(i + 1)
            );
    end generate adder_chain;

    overflow <= c(11) xor c(12);
end architecture structural;
