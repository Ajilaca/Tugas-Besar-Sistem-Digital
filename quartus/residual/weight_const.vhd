-- Bagian 1-8: tabel konstanta bobot + bias konvolusi satu stage (isi dari backbone_const_pkg):
--   STAGE 1: W_CONST1 (conv1, layer1)            336 konstanta
--   STAGE 2: W_CONST2 (layer2 + shortcut)         920 konstanta
--   STAGE 3: W_CONST3 (layer3 + shortcut)       3.632 konstanta
-- Bukan blok memori: tabel adalah konstanta, sehingga pemilihan nilai menurut alamat menjadi
-- rangkaian kombinasional (LUT) biasa. AUTO_ROM_RECOGNITION OFF di .qsf mencegah Quartus
-- memindahkannya ke M4K. Keluarannya diregister (1 clock).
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
    signal w_sel : std_logic_vector(11 downto 0);   -- hasil multiplexer konstanta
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
