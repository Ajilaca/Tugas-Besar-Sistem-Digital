-- Blok input: sinkronisasi KEY1, pencacah cnt, register x0..x9 dari SW, dan register xmax.
library ieee;
use ieee.std_logic_1164.all;
use work.smx_pkg.all;

entity smx_input is
    port (
        clk     : in  std_logic;
        rst_n   : in  std_logic;
        key1_n  : in  std_logic;
        sw      : in  std_logic_vector(9 downto 0);
        wr_x    : in  std_logic;
        inc_cnt : in  std_logic;
        key1_p  : out std_logic;
        full    : out std_logic;
        cnt_o   : out std_logic_vector(3 downto 0);
        x_o     : out x_array_t;
        xmax_o  : out std_logic_vector(9 downto 0)
    );
end entity smx_input;

architecture rtl of smx_input is
    signal s0, s1, s2   : std_logic;
    signal cnt, cnt_inc : std_logic_vector(3 downto 0);
    signal xr           : x_array_t;
    signal xmax, diff   : std_logic_vector(9 downto 0);
    signal ovf, lt, c0  : std_logic;
    signal ld_max       : std_logic;
    signal dec          : std_logic_vector(9 downto 0);
    signal sw_n         : std_logic_vector(9 downto 0);
begin
    process (clk, rst_n)
    begin
        if rst_n = '0' then
            s0 <= '1'; s1 <= '1'; s2 <= '1';
        elsif rising_edge(clk) then
            s0 <= key1_n; s1 <= s0; s2 <= s1;
        end if;
    end process;
    key1_p <= s2 and not s1;

    u_cnt : entity work.rca_n generic map (N => 4)
        port map (a => cnt, b => "0001", cin => '0', sum => cnt_inc, cout => open, overflow => open);

    full <= '1' when cnt = "1010" else '0';
    c0   <= '1' when cnt = "0000" else '0';

    dec_gen : for k in 0 to 9 generate
        dec(k) <= '1' when cnt = u4(k) else '0';
    end generate dec_gen;

    u_cmp : entity work.rca_n generic map (N => 10)
        port map (a => xmax, b => sw_n, cin => '1', sum => diff, cout => open, overflow => ovf);
    sw_n   <= not sw;
    lt     <= diff(9) xor ovf;
    ld_max <= wr_x and (c0 or lt);

    process (clk, rst_n)
    begin
        if rst_n = '0' then
            cnt  <= (others => '0');
            xr   <= (others => (others => '0'));
            xmax <= (others => '0');
        elsif rising_edge(clk) then
            if inc_cnt = '1' then
                cnt <= cnt_inc;
            end if;
            for k in 0 to 9 loop
                if wr_x = '1' and dec(k) = '1' then
                    xr(k) <= sw;
                end if;
            end loop;
            if ld_max = '1' then
                xmax <= sw;
            end if;
        end if;
    end process;

    cnt_o  <= cnt;
    x_o    <= xr;
    xmax_o <= xmax;
end architecture rtl;
