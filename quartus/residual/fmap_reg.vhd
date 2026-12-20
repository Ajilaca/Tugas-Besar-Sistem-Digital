-- Bagian 1-8: penyimpan feature map 800 x 8 bit dari register (flip-flop), TANPA blok memori M4K.
-- Isi: nilai Q3.5 (= Q5.7 >> 2, dibulatkan dan dijenuhkan di resnet_backbone.vhd).
-- Tulis: register nomor waddr diisi wdata saat we = 1 (enable flip-flop dari dekoder alamat).
-- Baca : multiplexer 800:1 memilih register nomor raddr, hasilnya diregister (keluar 1 clock kemudian,
--        sama seperti RAM sinkron sebelumnya sehingga FSM tidak berubah).
-- Alamat >= 800 tidak menulis apa pun dan terbaca 0.
-- Atribut ramstyle "logic" + AUTO_RAM_RECOGNITION OFF di .qsf memastikan Quartus tidak memakai M4K.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity fmap_reg is
    port (
        clk   : in  std_logic;
        we    : in  std_logic;
        waddr : in  std_logic_vector(10 downto 0);
        wdata : in  std_logic_vector(7 downto 0);
        raddr : in  std_logic_vector(10 downto 0);
        q     : out std_logic_vector(7 downto 0)
    );
end entity fmap_reg;

architecture rtl of fmap_reg is
    constant N : integer := 800;
    type reg_array_t is array (0 to N - 1) of std_logic_vector(7 downto 0);
    signal regs : reg_array_t;
    attribute ramstyle : string;
    attribute ramstyle of regs : signal is "logic";
begin
    process (clk)
        variable wa, ra : integer range 0 to 2047;
    begin
        if rising_edge(clk) then
            wa := to_integer(unsigned(waddr));
            ra := to_integer(unsigned(raddr));
            if we = '1' and wa < N then
                regs(wa) <= wdata;
            end if;
            if ra < N then
                q <= regs(ra);
            else
                q <= (others => '0');
            end if;
        end if;
    end process;
end architecture rtl;
