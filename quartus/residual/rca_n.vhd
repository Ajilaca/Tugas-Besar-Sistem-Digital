-- Ripple carry adder lebar N, disusun dari full_adder buatan tim (sama seperti rca_12bit, tapi lebar generic
-- dan punya carry-in agar bisa dipakai untuk pengurangan: a - b = a + not(b) + 1).
library ieee;
use ieee.std_logic_1164.all;

entity rca_n is
    generic (N : positive := 12);
    port (
        a        : in  std_logic_vector(N - 1 downto 0);
        b        : in  std_logic_vector(N - 1 downto 0);
        cin      : in  std_logic;
        sum      : out std_logic_vector(N - 1 downto 0);
        cout     : out std_logic;
        overflow : out std_logic   -- overflow untuk bilangan signed
    );
end entity rca_n;

architecture structural of rca_n is
    signal c : std_logic_vector(N downto 0);
begin
    c(0) <= cin;

    adder_chain : for i in 0 to N - 1 generate
        fa_inst : entity work.full_adder
            port map (a => a(i), b => b(i), cin => c(i), sum => sum(i), cout => c(i + 1));
    end generate adder_chain;

    cout     <= c(N);
    overflow <= c(N - 1) xor c(N);
end architecture structural;
