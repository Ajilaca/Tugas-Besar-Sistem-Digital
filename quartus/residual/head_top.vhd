-- Menggabungkan FC layer, argmax, dan softmax (bagian 9-11) menjadi digit prediksi dan persen keyakinan.
library ieee;
use ieee.std_logic_1164.all;
use work.head_types_pkg.all;

entity head_top is
    port (
        clk     : in  std_logic;
        rst_n   : in  std_logic;
        start   : in  std_logic;
        gap     : in  gap_vec_t;
        pred    : out std_logic_vector(3 downto 0);
        pct     : out std_logic_vector(6 downto 0);
        logits  : out logit_vec_t;
        busy    : out std_logic;
        done    : out std_logic
    );
end entity head_top;

architecture rtl of head_top is
    signal logit_s : logit_vec_t;
    signal fc_done, am_done, sm_done : std_logic;
    signal zmax    : logit_t;
    signal busy_r  : std_logic;
begin
    fc_u : entity work.fc_layer
        port map (clk => clk, rst_n => rst_n, start => start, gap => gap, logits => logit_s, done => fc_done);

    am_u : entity work.argmax_unit
        port map (clk => clk, rst_n => rst_n, start => fc_done, logits => logit_s,
                  max_val => zmax, max_idx => pred, done => am_done);

    sm_u : entity work.softmax_pct
        port map (clk => clk, rst_n => rst_n, start => am_done, logits => logit_s, zmax => zmax,
                  pct => pct, done => sm_done);

    process (clk, rst_n)
    begin
        if rst_n = '0' then
            busy_r <= '0';
        elsif rising_edge(clk) then
            if start = '1' then
                busy_r <= '1';
            elsif sm_done = '1' then
                busy_r <= '0';
            end if;
        end if;
    end process;

    logits <= logit_s;
    busy   <= busy_r;
    done   <= sm_done;
end architecture rtl;
