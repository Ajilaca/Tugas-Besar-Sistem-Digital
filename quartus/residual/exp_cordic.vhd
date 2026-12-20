-- e^x untuk softmax memakai CORDIC hiperbolik (cordic_hyp dari branch main).
--   Input  : k (0..255), artinya x = -k/32   (selisih logit terhadap logit maksimum, langkah 1/32)
--   Output : E = 32768 * e^(-k/32)          (Q1.15 tanpa tanda, E(0) = 32768 = 1.0)
--
-- CORDIC hanya konvergen untuk |z| < 1.118, padahal k/32 bisa sampai 7.97, jadi dipakai reduksi range:
--   k/32 = q*ln2 + r,  0 <= r < ln2      ->     e^(-k/32) = e^(-r) * 2^(-q)
--   1. S_RED   : r = k/32, kurangi ln2 berulang (RCA) sambil menghitung q           (maks 11 kali)
--   2. S_CORD  : z = -r masuk cordic_hyp                                            (16 stage)
--   3. S_SUM   : e^(-r) = cosh(-r) + sinh(-r)                                       (RCA, Q3.17)
--   4. S_SHIFT : bagi 2^(q+2): Q3.17 -> Q1.15 (>>2) sekaligus * 2^(-q), dengan pembulatan:
--                round(e / 2^n) = ((e >> (n-1)) + 1) >> 1,  n = q+2
--   k = 0 langsung E = 32768 (e^0 = 1 persis), tanpa CORDIC.
-- Model bit-exact: training/tiny_resnet8/gen_head_vhdl.py, fungsi cordic_exp().
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity exp_cordic is
    port (
        clk   : in  std_logic;
        rst_n : in  std_logic;
        start : in  std_logic;
        k     : in  std_logic_vector(7 downto 0);
        e_out : out std_logic_vector(15 downto 0);
        done  : out std_logic
    );
end entity exp_cordic;

architecture rtl of exp_cordic is
    constant W      : positive := 20;      -- format cordic_hyp: Q3.17
    constant FRAC   : positive := 17;
    constant STAGES : positive := 16;
    -- ln2 dalam Q?.17 = round(0.693147 * 2^17) = 90852, 21 bit (bit 20 = tanda hasil pengurangan)
    constant LN2_N  : std_logic_vector(20 downto 0) := not std_logic_vector(to_unsigned(90852, 21));

    type state_t is (S_IDLE, S_RED, S_CORD, S_CWAIT, S_SUM, S_SHIFT, S_ROUND);
    signal st : state_t;

    signal rem_r, rem_d   : std_logic_vector(20 downto 0);   -- sisa r (positif, < 2^20)
    signal q_r, q_inc     : std_logic_vector(3 downto 0);
    signal q_dec          : std_logic_vector(3 downto 0);
    signal rem_lo_n       : std_logic_vector(W - 1 downto 0);
    signal z_neg          : std_logic_vector(W - 1 downto 0);
    signal c_rst          : std_logic;
    signal c_in_valid     : std_logic;
    signal c_out_valid    : std_logic;
    signal c_cosh, c_sinh : signed(W - 1 downto 0);
    signal cosh_v, sinh_v : std_logic_vector(W - 1 downto 0);
    signal e_sum          : std_logic_vector(W - 1 downto 0);
    signal v_r, v_inc     : std_logic_vector(W - 1 downto 0);
    signal e_r            : std_logic_vector(15 downto 0);
begin
    -- r - ln2 (ge = hasilnya >= 0)
    sub_ln2 : entity work.rca_n generic map (N => 21)
        port map (a => rem_r, b => LN2_N, cin => '1', sum => rem_d, cout => open, overflow => open);
    inc_q : entity work.rca_n generic map (N => 4)
        port map (a => q_r, b => "0000", cin => '1', sum => q_inc, cout => open, overflow => open);
    dec_q : entity work.rca_n generic map (N => 4)
        port map (a => q_r, b => "1111", cin => '0', sum => q_dec, cout => open, overflow => open);

    -- z = -r  (r < ln2 < 2^17, muat di 20 bit)
    rem_lo_n <= not rem_r(W - 1 downto 0);
    neg_r : entity work.rca_n generic map (N => W)
        port map (a => rem_lo_n, b => (W - 1 downto 0 => '0'), cin => '1', sum => z_neg,
                  cout => open, overflow => open);

    c_rst <= not rst_n;
    cordic_u : entity work.cordic_hyp
        generic map (W => W, FRAC => FRAC, STAGES => STAGES)
        port map (clk => clk, rst => c_rst, in_valid => c_in_valid, z_in => signed(z_neg),
                  out_valid => c_out_valid, cosh_out => c_cosh, sinh_out => c_sinh);

    -- e^(-r) = cosh + sinh
    cosh_v <= std_logic_vector(c_cosh);
    sinh_v <= std_logic_vector(c_sinh);
    add_cs : entity work.rca_n generic map (N => W)
        port map (a => cosh_v, b => sinh_v, cin => '0', sum => e_sum, cout => open, overflow => open);

    -- pembulatan: + 1 sebelum geser terakhir
    inc_v : entity work.rca_n generic map (N => W)
        port map (a => v_r, b => (W - 1 downto 0 => '0'), cin => '1', sum => v_inc,
                  cout => open, overflow => open);

    process (clk, rst_n)
    begin
        if rst_n = '0' then
            st <= S_IDLE; rem_r <= (others => '0'); q_r <= (others => '0'); v_r <= (others => '0');
            e_r <= (others => '0'); c_in_valid <= '0'; done <= '0';
        elsif rising_edge(clk) then
            done       <= '0';
            c_in_valid <= '0';
            case st is
                when S_IDLE =>
                    if start = '1' then
                        if k = "00000000" then
                            e_r  <= std_logic_vector(to_unsigned(32768, 16));
                            done <= '1';
                        else
                            rem_r <= '0' & k & "000000000000";   -- k/32 dalam Q?.17 = k << 12
                            q_r   <= (others => '0');
                            st    <= S_RED;
                        end if;
                    end if;
                when S_RED =>
                    if rem_d(20) = '0' then                      -- r >= ln2: kurangi lagi
                        rem_r <= rem_d;
                        q_r   <= q_inc;
                    else
                        st <= S_CORD;
                    end if;
                when S_CORD =>
                    c_in_valid <= '1';
                    st         <= S_CWAIT;
                when S_CWAIT =>
                    if c_out_valid = '1' then
                        st <= S_SUM;
                    end if;
                when S_SUM =>
                    v_r <= '0' & e_sum(W - 1 downto 1);          -- geser pertama (e positif)
                    st  <= S_SHIFT;
                when S_SHIFT =>                                  -- q geser lagi -> total n-1 = q+1
                    if q_r = "0000" then
                        st <= S_ROUND;
                    else
                        v_r <= '0' & v_r(W - 1 downto 1);
                        q_r <= q_dec;
                    end if;
                when S_ROUND =>
                    e_r  <= v_inc(16 downto 1);                  -- (v + 1) >> 1
                    done <= '1';
                    st   <= S_IDLE;
            end case;
        end if;
    end process;

    e_out <= e_r;
end architecture rtl;
