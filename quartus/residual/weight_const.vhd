-- Memilih satu bobot atau bias dari tabel konstanta stage-nya (336, 920, atau 3632 entri) berdasarkan alamat.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.backbone_const_pkg.all;

entity weight_const is
    generic (STAGE : integer range 1 to 3 := 1);
    port (
        clk  : in  std_logic;
        addr : in  std_logic_vector(11 downto 0);
        q    : out std_logic_vector(11 downto 0)
    );
end entity weight_const;

architecture rtl of weight_const is
    signal w_sel : std_logic_vector(11 downto 0);
begin
    g1 : if STAGE = 1 generate
        w_sel <= W_CONST1(to_integer(unsigned(addr)));
    end generate;
    g2 : if STAGE = 2 generate
        w_sel <= W_CONST2(to_integer(unsigned(addr)));
    end generate;
    g3 : if STAGE = 3 generate
        w_sel <= W_CONST3(to_integer(unsigned(addr)));
    end generate;

    process (clk)
    begin
        if rising_edge(clk) then
            q <= w_sel;
        end if;
    end process;
end architecture rtl;
