-- Bagian 9 (blok MUL): pengali sekuensial shift-and-add, signed 12 bit x signed 14 bit -> signed 26 bit.
-- Satu bit pengali per clock (14 clock). Bit tanda pengali (bit 13) bernilai -2^13, jadi langkah terakhir
-- mengurangkan (two's complement). Penjumlahan memakai rca_n (full_adder tim).
-- Hasil penuh (tanpa pemotongan / pembulatan) supaya bit-exact dengan model Python.
library ieee;
use ieee.std_logic_1164.all;

entity mul_seq is
    port (
        clk   : in  std_logic;
        rst_n : in  std_logic;
        start : in  std_logic;                      -- pulsa 1 clock, diabaikan saat busy
        w     : in  std_logic_vector(11 downto 0);  -- bobot Q5.7 (multiplicand)
        x     : in  std_logic_vector(13 downto 0);  -- input Q7.7 (multiplier)
        prod  : out std_logic_vector(25 downto 0);  -- hasil Q?.14
        busy  : out std_logic;
        done  : out std_logic                       -- pulsa 1 clock saat prod valid
    );
end entity mul_seq;

architecture rtl of mul_seq is
    signal md     : std_logic_vector(25 downto 0);  -- multiplicand, digeser kiri tiap langkah
    signal mr     : std_logic_vector(13 downto 0);  -- multiplier, digeser kanan tiap langkah
    signal acc    : std_logic_vector(25 downto 0);
    signal cnt    : std_logic_vector(3 downto 0);
    signal busy_r : std_logic;

    signal last    : std_logic;
    signal sub     : std_logic;
    signal addend  : std_logic_vector(25 downto 0);
    signal b_in    : std_logic_vector(25 downto 0);
    signal acc_nx  : std_logic_vector(25 downto 0);
    signal cnt_nx  : std_logic_vector(3 downto 0);
begin
    last   <= '1' when cnt = "1101" else '0';            -- langkah ke-13 = bit tanda
    sub    <= last and mr(0);
    addend <= md when mr(0) = '1' else (others => '0');
    b_in   <= not addend when sub = '1' else addend;

    add_u : entity work.rca_n generic map (N => 26)
        port map (a => acc, b => b_in, cin => sub, sum => acc_nx, cout => open, overflow => open);

    inc_u : entity work.rca_n generic map (N => 4)
        port map (a => cnt, b => "0000", cin => '1', sum => cnt_nx, cout => open, overflow => open);

    process (clk, rst_n)
    begin
        if rst_n = '0' then
            md <= (others => '0'); mr <= (others => '0'); acc <= (others => '0');
            cnt <= (others => '0'); busy_r <= '0'; done <= '0';
        elsif rising_edge(clk) then
            done <= '0';
            if busy_r = '0' then
                if start = '1' then
                    md     <= (25 downto 12 => w(11)) & w;   -- sign extend ke 26 bit
                    mr     <= x;
                    acc    <= (others => '0');
                    cnt    <= (others => '0');
                    busy_r <= '1';
                end if;
            else
                acc <= acc_nx;
                md  <= md(24 downto 0) & '0';
                mr  <= '0' & mr(13 downto 1);
                if last = '1' then
                    busy_r <= '0';
                    done   <= '1';
                else
                    cnt <= cnt_nx;
                end if;
            end if;
        end if;
    end process;

    prod <= acc;
    busy <= busy_r;
end architecture rtl;
