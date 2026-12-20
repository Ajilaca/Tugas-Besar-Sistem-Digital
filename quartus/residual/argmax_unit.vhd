-- Bagian 11 (Comp max): cari logit terbesar dan indeksnya, satu logit per clock.
-- Nilai awal max = -inf (bilangan paling negatif). Update hanya jika max < z[j] (ketat), jadi
-- bila seri yang diambil indeks terkecil (sama dengan numpy argmax).
-- Perbandingan signed: max < z  <=>  tanda(max - z) xor overflow, dengan pengurang rca_n.
-- Catatan: argmax(softmax(z)) = argmax(z), jadi prediksi cukup dari logit; softmax hanya untuk persen.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.head_types_pkg.all;

entity argmax_unit is
    port (
        clk     : in  std_logic;
        rst_n   : in  std_logic;
        start   : in  std_logic;
        logits  : in  logit_vec_t;
        max_val : out logit_t;
        max_idx : out std_logic_vector(3 downto 0);
        done    : out std_logic
    );
end entity argmax_unit;

architecture rtl of argmax_unit is
    signal busy   : std_logic;
    signal j_cnt, j_nx : std_logic_vector(3 downto 0);
    signal maxv   : logit_t;
    signal idx    : std_logic_vector(3 downto 0);
    signal z      : logit_t;
    signal z_n    : logit_t;
    signal diff   : logit_t;
    signal ovf    : std_logic;
    signal lt     : std_logic;
    constant NEG_INF : logit_t := (LOGIT_W - 1 => '1', others => '0');
begin
    z <= logits(to_integer(unsigned(j_cnt)));
    z_n <= not z;

    sub_u : entity work.rca_n generic map (N => LOGIT_W)        -- maxv - z
        port map (a => maxv, b => z_n, cin => '1', sum => diff, cout => open, overflow => ovf);
    lt <= diff(LOGIT_W - 1) xor ovf;

    inc_j : entity work.rca_n generic map (N => 4)
        port map (a => j_cnt, b => "0000", cin => '1', sum => j_nx, cout => open, overflow => open);

    process (clk, rst_n)
    begin
        if rst_n = '0' then
            busy <= '0'; j_cnt <= (others => '0'); maxv <= NEG_INF; idx <= (others => '0'); done <= '0';
        elsif rising_edge(clk) then
            done <= '0';
            if busy = '0' then
                if start = '1' then
                    maxv  <= NEG_INF;
                    idx   <= (others => '0');
                    j_cnt <= (others => '0');
                    busy  <= '1';
                end if;
            else
                if lt = '1' then
                    maxv <= z;
                    idx  <= j_cnt;
                end if;
                if j_cnt = "1001" then
                    busy <= '0';
                    done <= '1';
                else
                    j_cnt <= j_nx;
                end if;
            end if;
        end if;
    end process;

    max_val <= maxv;
    max_idx <= idx;
end architecture rtl;
