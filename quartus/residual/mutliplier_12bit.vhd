-- Pengali sekuensial shift-and-add (struktur asli Brian: akumulator digeser kanan tiap langkah).
-- Diperbaiki agar bit-exact dengan model Python:
--   * bit yang tergeser keluar dari akumulator tidak dibuang, tetapi masuk ke register pengali (lo),
--     sehingga hasil akhirnya hasil kali PENUH (tidak dipotong ke 12 bit, tidak ada pembulatan per langkah);
--   * pengali b cukup 7 bit tanpa tanda: input perkalian di backbone selalu >= 0 (keluaran ReLU atau
--     gambar 0/1) dan disimpan sebagai Q3.5 8 bit, jadi 7 langkah (7 clock), bukan 12;
--   * penjumlahan memakai rca_n (full_adder tim), bukan operator '+'.
--   prod = a * b   (a: bobot Q5.7 signed 12 bit, b: isi feature map 0..127, prod: signed 19 bit)
library ieee;
use ieee.std_logic_1164.all;

entity multiplier_12bit is
    port (
        clk   : in  std_logic;
        rst_n : in  std_logic;
        start : in  std_logic;                      -- pulsa 1 clock, diabaikan saat sibuk
        a     : in  std_logic_vector(11 downto 0);  -- multiplicand (bobot), signed
        b     : in  std_logic_vector(6 downto 0);   -- multiplier (isi feature map), unsigned
        prod  : out std_logic_vector(18 downto 0);  -- hasil kali penuh, signed
        done  : out std_logic                       -- pulsa 1 clock saat prod valid
    );
end entity multiplier_12bit;

architecture rtl of multiplier_12bit is
    signal a_reg  : std_logic_vector(12 downto 0);  -- a diperpanjang tanda ke 13 bit
    signal hi     : std_logic_vector(12 downto 0);  -- bagian atas hasil (akumulator)
    signal lo     : std_logic_vector(6 downto 0);   -- sisa pengali + bit hasil yang tergeser keluar
    signal count  : std_logic_vector(2 downto 0);
    signal busy   : std_logic;

    signal addend   : std_logic_vector(12 downto 0);
    signal next_sum : std_logic_vector(12 downto 0);
    signal count_n  : std_logic_vector(2 downto 0);
    signal last     : std_logic;
begin
    addend <= a_reg when lo(0) = '1' else (others => '0');

    add_u : entity work.rca_n generic map (N => 13)
        port map (a => hi, b => addend, cin => '0', sum => next_sum, cout => open, overflow => open);
    inc_u : entity work.rca_n generic map (N => 3)
        port map (a => count, b => "000", cin => '1', sum => count_n, cout => open, overflow => open);

    last <= '1' when count = "110" else '0';

    seq_proc : process (clk, rst_n)
    begin
        if rst_n = '0' then
            a_reg <= (others => '0'); hi <= (others => '0'); lo <= (others => '0');
            count <= (others => '0'); busy <= '0'; done <= '0';
        elsif rising_edge(clk) then
            done <= '0';
            if start = '1' and busy = '0' then
                a_reg <= a(11) & a;
                hi    <= (others => '0');
                lo    <= b;
                count <= (others => '0');
                busy  <= '1';
            elsif busy = '1' then
                -- geser kanan {hi, lo}: bit 0 hasil penjumlahan masuk ke lo (tidak dibuang)
                hi <= next_sum(12) & next_sum(12 downto 1);
                lo <= next_sum(0) & lo(6 downto 1);
                if last = '1' then
                    busy <= '0';
                    done <= '1';
                else
                    count <= count_n;
                end if;
            end if;
        end if;
    end process seq_proc;

    -- |a*b| < 2^18, jadi hi muat 12 bit: hasil = hi(11..0) & lo
    prod <= hi(11 downto 0) & lo;
end architecture rtl;
