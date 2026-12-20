-- Bagian 10: Softmax, hanya untuk confidence kelas pemenang dalam persen 2 digit.
--   p_max = e^0 / sum_j e^(z_j - z_max) = 1 / S
-- Langkah:
--   1. zp   = z_max + 256                                   (256 = setengah langkah, untuk pembulatan)
--   2. k_j  = (zp - z_j) >> 9, clamp 255                    (selisih dalam langkah 1/32, maks 8.0)
--   3. S   += E(k_j) = 32768*e^(-k_j/32)                    (dihitung CORDIC hiperbolik, exp_cordic.vhd)
--   4. pct  = (100*32768 + S/2) / S                         (pembagian restoring 7 bit), clamp 99
-- Semua penjumlahan/pengurangan memakai rca_n (full_adder tim).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.head_types_pkg.all;

entity softmax_pct is
    port (
        clk    : in  std_logic;
        rst_n  : in  std_logic;
        start  : in  std_logic;
        logits : in  logit_vec_t;
        zmax   : in  logit_t;                       -- dari argmax_unit
        pct    : out std_logic_vector(6 downto 0);  -- 0..99
        done   : out std_logic
    );
end entity softmax_pct;

architecture rtl of softmax_pct is
    type state_t is (S_IDLE, S_PREP, S_DIFF, S_EXP, S_EXPW, S_ADDE, S_DIV_INIT, S_DIV, S_CLAMP);
    signal st : state_t;

    signal j_cnt, j_nx   : std_logic_vector(3 downto 0);
    signal zp, zp_nx     : logit_t;
    signal t_nx          : logit_t;
    signal k_reg, k_nx   : std_logic_vector(7 downto 0);
    signal s_sum, s_nx   : std_logic_vector(20 downto 0);   -- maks 10 * 32768 = 327680
    signal e_val         : std_logic_vector(20 downto 0);
    signal exp_start     : std_logic;
    signal exp_e         : std_logic_vector(15 downto 0);
    signal exp_done      : std_logic;

    -- pembagian: R / T, T = S << 6 lalu digeser kanan, 7 langkah
    signal r_reg, t_reg  : std_logic_vector(26 downto 0);   -- unsigned, bit 26 = 0 (cadangan tanda)
    signal n_nx          : std_logic_vector(26 downto 0);
    signal d_nx          : std_logic_vector(26 downto 0);
    signal ge            : std_logic;
    signal q_reg         : std_logic_vector(6 downto 0);
    signal c_cnt, c_nx   : std_logic_vector(2 downto 0);
    signal q100          : std_logic_vector(7 downto 0);
    signal pct_r         : std_logic_vector(6 downto 0);
    signal zj_n          : logit_t;
    signal s_half, t_n   : std_logic_vector(26 downto 0);
    signal q_ext         : std_logic_vector(7 downto 0);

    constant C256    : logit_t := std_logic_vector(to_unsigned(256, LOGIT_W));
    constant N100    : std_logic_vector(26 downto 0) := std_logic_vector(to_unsigned(100 * 32768, 27));
    constant NEG100  : std_logic_vector(7 downto 0) := not std_logic_vector(to_unsigned(100, 8));
begin
    zj_n   <= not logits(to_integer(unsigned(j_cnt)));
    s_half <= "0000000" & s_sum(20 downto 1);
    t_n    <= not t_reg;
    q_ext  <= '0' & q_reg;

    -- 1. zp = zmax + 256
    add256 : entity work.rca_n generic map (N => LOGIT_W)
        port map (a => zmax, b => C256, cin => '0', sum => zp_nx, cout => open, overflow => open);

    -- 2. t = zp - z_j  (selalu >= 0)
    subz : entity work.rca_n generic map (N => LOGIT_W)
        port map (a => zp, b => zj_n, cin => '1', sum => t_nx,
                  cout => open, overflow => open);
    k_nx <= t_nx(16 downto 9) when t_nx(LOGIT_W - 1 downto 17) = (LOGIT_W - 1 downto 17 => '0')
            else (others => '1');

    -- 3. E(k) dari CORDIC, lalu S += E(k)
    exp_u : entity work.exp_cordic
        port map (clk => clk, rst_n => rst_n, start => exp_start, k => k_reg,
                  e_out => exp_e, done => exp_done);
    exp_start <= '1' when st = S_EXP else '0';
    e_val <= "00000" & exp_e;
    adde : entity work.rca_n generic map (N => 21)
        port map (a => s_sum, b => e_val, cin => '0', sum => s_nx, cout => open, overflow => open);

    -- 4a. N = 100*32768 + S/2
    addn : entity work.rca_n generic map (N => 27)
        port map (a => N100, b => s_half, cin => '0', sum => n_nx,
                  cout => open, overflow => open);
    -- 4b. R - T, ge = (R >= T)
    subd : entity work.rca_n generic map (N => 27)
        port map (a => r_reg, b => t_n, cin => '1', sum => d_nx, cout => open, overflow => open);
    ge <= not d_nx(26);
    -- 4c. clamp: q >= 100 -> 99
    subq : entity work.rca_n generic map (N => 8)
        port map (a => q_ext, b => NEG100, cin => '1', sum => q100, cout => open, overflow => open);

    inc_j : entity work.rca_n generic map (N => 4)
        port map (a => j_cnt, b => "0000", cin => '1', sum => j_nx, cout => open, overflow => open);
    inc_c : entity work.rca_n generic map (N => 3)
        port map (a => c_cnt, b => "000", cin => '1', sum => c_nx, cout => open, overflow => open);

    process (clk, rst_n)
    begin
        if rst_n = '0' then
            st <= S_IDLE; j_cnt <= (others => '0'); zp <= (others => '0'); k_reg <= (others => '0');
            s_sum <= (others => '0'); r_reg <= (others => '0'); t_reg <= (others => '0');
            q_reg <= (others => '0'); c_cnt <= (others => '0'); pct_r <= (others => '0'); done <= '0';
        elsif rising_edge(clk) then
            done <= '0';
            case st is
                when S_IDLE =>
                    if start = '1' then
                        st <= S_PREP;
                    end if;
                when S_PREP =>
                    zp    <= zp_nx;
                    s_sum <= (others => '0');
                    j_cnt <= (others => '0');
                    st    <= S_DIFF;
                when S_DIFF =>
                    k_reg <= k_nx;
                    st    <= S_EXP;
                when S_EXP =>                          -- exp_start = '1' di state ini
                    st <= S_EXPW;
                when S_EXPW =>
                    if exp_done = '1' then
                        st <= S_ADDE;
                    end if;
                when S_ADDE =>
                    s_sum <= s_nx;
                    if j_cnt = "1001" then
                        st <= S_DIV_INIT;
                    else
                        j_cnt <= j_nx;
                        st    <= S_DIFF;
                    end if;
                when S_DIV_INIT =>
                    r_reg <= n_nx;
                    t_reg <= '0' & s_sum(19 downto 0) & "000000";      -- S << 6 (S <= 327680 < 2^19)
                    q_reg <= (others => '0');
                    c_cnt <= (others => '0');
                    st    <= S_DIV;
                when S_DIV =>
                    if ge = '1' then
                        r_reg <= d_nx;
                    end if;
                    q_reg <= q_reg(5 downto 0) & ge;
                    t_reg <= '0' & t_reg(26 downto 1);
                    if c_cnt = "110" then
                        st <= S_CLAMP;
                    else
                        c_cnt <= c_nx;
                    end if;
                when S_CLAMP =>
                    if q100(7) = '0' then                 -- q - 100 >= 0
                        pct_r <= std_logic_vector(to_unsigned(99, 7));
                    else
                        pct_r <= q_reg;
                    end if;
                    done <= '1';
                    st   <= S_IDLE;
            end case;
        end if;
    end process;

    pct <= pct_r;
end architecture rtl;
