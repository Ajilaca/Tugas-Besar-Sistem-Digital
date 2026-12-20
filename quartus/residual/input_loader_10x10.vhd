-- Input gambar 10x10 biner dari 10 switch, satu baris per tekan tombol.
--   Setiap pulsa load: baris row_in (SW9 = kolom 0 / kiri ... SW0 = kolom 9 / kanan) digeser masuk.
--   Setelah 10 kali load, full = '1' dan image berisi gambar lengkap:
--     image(99 downto 90) = baris 0 (atas) ... image(9 downto 0) = baris 9 (bawah).
--   Load diabaikan saat full. clear mengosongkan gambar untuk input baru.
--   Penghitung baris memakai rca_n (dibangun dari full_adder tim).
library ieee;
use ieee.std_logic_1164.all;

entity input_loader_10x10 is
    port (
        clk     : in  std_logic;
        rst_n   : in  std_logic;
        clear   : in  std_logic;                       -- pulsa 1 clock: mulai input baru
        load    : in  std_logic;                       -- pulsa 1 clock: simpan baris
        row_in  : in  std_logic_vector(9 downto 0);
        image   : out std_logic_vector(99 downto 0);
        row_cnt : out std_logic_vector(3 downto 0);    -- jumlah baris terisi (0..10)
        full    : out std_logic
    );
end entity input_loader_10x10;

architecture rtl of input_loader_10x10 is
    signal img_r    : std_logic_vector(99 downto 0);
    signal cnt_r    : std_logic_vector(3 downto 0);
    signal cnt_inc  : std_logic_vector(3 downto 0);
    signal full_s   : std_logic;
begin
    inc_u : entity work.rca_n
        generic map (N => 4)
        port map (a => cnt_r, b => "0000", cin => '1', sum => cnt_inc, cout => open, overflow => open);

    full_s <= '1' when cnt_r = "1010" else '0';

    process (clk, rst_n)
    begin
        if rst_n = '0' then
            img_r <= (others => '0');
            cnt_r <= (others => '0');
        elsif rising_edge(clk) then
            if clear = '1' then
                img_r <= (others => '0');
                cnt_r <= (others => '0');
            elsif load = '1' and full_s = '0' then
                img_r <= img_r(89 downto 0) & row_in;   -- baris lama naik, baris baru di bawah
                cnt_r <= cnt_inc;
            end if;
        end if;
    end process;

    image   <= img_r;
    row_cnt <= cnt_r;
    full    <= full_s;
end architecture rtl;
