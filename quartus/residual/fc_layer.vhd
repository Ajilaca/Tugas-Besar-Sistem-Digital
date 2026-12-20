-- Bagian 9: Fully Connected layer, 16 input -> 10 logit.
--   logit[j] = (bias[j] << 7) + sum_{i=0..15} gap[i] * w[j][i]      (skala 2^14, sama dengan Python)
-- Satu pengali (mul_seq) dipakai bergantian: 160 MAC, sekitar 16 clock per MAC.
-- Mux input dipilih counter i, mux bobot dipilih alamat {j,i} (ROM 160 entri), mux bias dipilih j.
-- Bias hanya dimasukkan sekali sebagai nilai awal akumulator (bukan di setiap penjumlahan).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.head_types_pkg.all;
use work.head_const_pkg.all;

entity fc_layer is
    port (
        clk    : in  std_logic;
        rst_n  : in  std_logic;
        start  : in  std_logic;       -- pulsa 1 clock; input gap harus stabil sampai done
        gap    : in  gap_vec_t;
        logits : out logit_vec_t;
        done   : out std_logic        -- pulsa 1 clock
    );
end entity fc_layer;

architecture rtl of fc_layer is
    type state_t is (S_IDLE, S_BIAS, S_MUL, S_WAIT, S_STORE);
    signal st : state_t;

    signal i_cnt, j_cnt   : std_logic_vector(3 downto 0);
    signal i_nx, j_nx     : std_logic_vector(3 downto 0);
    signal acc, acc_nx    : std_logic_vector(LOGIT_W - 1 downto 0);
    signal logit_r        : logit_vec_t;

    signal mul_start, mul_done : std_logic;
    signal mul_x   : std_logic_vector(13 downto 0);
    signal mul_w   : std_logic_vector(11 downto 0);
    signal prod    : std_logic_vector(25 downto 0);
    signal bias    : std_logic_vector(11 downto 0);
    signal bias_q14 : std_logic_vector(LOGIT_W - 1 downto 0);
begin
    -- mux / ROM
    mul_x    <= gap(to_integer(unsigned(i_cnt)));
    mul_w    <= FC_W_ROM(to_integer(unsigned(std_logic_vector'(j_cnt & i_cnt))));
    bias     <= FC_B_ROM(to_integer(unsigned(j_cnt)));
    bias_q14 <= (LOGIT_W - 1 downto 19 => bias(11)) & bias & "0000000";   -- sign extend, << 7

    mul_start <= '1' when st = S_MUL else '0';

    mul_u : entity work.mul_seq
        port map (clk => clk, rst_n => rst_n, start => mul_start, w => mul_w, x => mul_x,
                  prod => prod, busy => open, done => mul_done);

    -- ADD: acc + prod (prod maksimal sekitar 18 bit, dipotong ke 24 bit aman)
    add_u : entity work.rca_n generic map (N => LOGIT_W)
        port map (a => acc, b => prod(LOGIT_W - 1 downto 0), cin => '0', sum => acc_nx,
                  cout => open, overflow => open);

    inc_i : entity work.rca_n generic map (N => 4)
        port map (a => i_cnt, b => "0000", cin => '1', sum => i_nx, cout => open, overflow => open);
    inc_j : entity work.rca_n generic map (N => 4)
        port map (a => j_cnt, b => "0000", cin => '1', sum => j_nx, cout => open, overflow => open);

    process (clk, rst_n)
    begin
        if rst_n = '0' then
            st <= S_IDLE; i_cnt <= (others => '0'); j_cnt <= (others => '0');
            acc <= (others => '0'); logit_r <= (others => (others => '0')); done <= '0';
        elsif rising_edge(clk) then
            done <= '0';
            case st is
                when S_IDLE =>
                    if start = '1' then
                        j_cnt <= (others => '0');
                        st    <= S_BIAS;
                    end if;
                when S_BIAS =>                      -- acc = bias[j] << 7
                    acc   <= bias_q14;
                    i_cnt <= (others => '0');
                    st    <= S_MUL;
                when S_MUL =>                       -- mulai gap[i] * w[j][i]
                    st <= S_WAIT;
                when S_WAIT =>
                    if mul_done = '1' then
                        acc <= acc_nx;              -- acc += prod
                        if i_cnt = "1111" then
                            st <= S_STORE;
                        else
                            i_cnt <= i_nx;
                            st    <= S_MUL;
                        end if;
                    end if;
                when S_STORE =>
                    logit_r(to_integer(unsigned(j_cnt))) <= acc;
                    if j_cnt = "1001" then
                        done <= '1';
                        st   <= S_IDLE;
                    else
                        j_cnt <= j_nx;
                        st    <= S_BIAS;
                    end if;
            end case;
        end if;
    end process;

    logits <= logit_r;
end architecture rtl;
