-- Tampilan 4 HEX: BIN2BCD sekuensional (double dabble, 14 clock, add-3 dari gerbang boolean) dan 4 decoder 7-segmen.
library ieee;
use ieee.std_logic_1164.all;

entity smx_display is
    port (
        clk    : in  std_logic;
        rst_n  : in  std_logic;
        sw     : in  std_logic_vector(9 downto 0);
        p      : in  std_logic_vector(13 downto 0);
        ld_b   : in  std_logic;
        sh_b   : in  std_logic;
        clr_k  : in  std_logic;
        inc_k  : in  std_logic;
        set_ph : in  std_logic;
        kl     : out std_logic;
        ph_o   : out std_logic;
        hex0   : out std_logic_vector(6 downto 0);
        hex1   : out std_logic_vector(6 downto 0);
        hex2   : out std_logic_vector(6 downto 0);
        hex3   : out std_logic_vector(6 downto 0)
    );
end entity smx_display;

architecture rtl of smx_display is
    constant Z10 : std_logic_vector(9 downto 0) := (others => '0');
    signal sw_x, sw_abs : std_logic_vector(9 downto 0);
    signal v            : std_logic_vector(13 downto 0);
    signal sreg, adj    : std_logic_vector(29 downto 0);
    signal k, k_inc     : std_logic_vector(3 downto 0);
    signal ph, neg      : std_logic;
    signal d3           : std_logic_vector(3 downto 0);
    signal bl3          : std_logic;
begin
    sw_x <= sw xor (9 downto 0 => sw(9));
    u_abs : entity work.rca_n generic map (N => 10)
        port map (a => sw_x, b => Z10, cin => sw(9), sum => sw_abs, cout => open, overflow => open);

    v <= p when ph = '1' else "0000" & sw_abs;

    dgt : for n in 0 to 3 generate
        signal b0, b1, b2, b3, t, u, a : std_logic;
    begin
        b0 <= sreg(14 + 4 * n);
        b1 <= sreg(15 + 4 * n);
        b2 <= sreg(16 + 4 * n);
        b3 <= sreg(17 + 4 * n);
        t  <= b1 or b0;
        u  <= b2 and t;
        a  <= b3 or u;
        adj(14 + 4 * n) <= b0 xor a;
        adj(15 + 4 * n) <= b1 xor (a and not b0);
        adj(16 + 4 * n) <= b2 xor (a and t);
        adj(17 + 4 * n) <= b3 xor u;
    end generate dgt;
    adj(13 downto 0) <= sreg(13 downto 0);

    u_k : entity work.rca_n generic map (N => 4)
        port map (a => k, b => "0001", cin => '0', sum => k_inc, cout => open, overflow => open);
    kl <= '1' when k = "1101" else '0';

    process (clk, rst_n)
    begin
        if rst_n = '0' then
            sreg <= (others => '0');
            k    <= (others => '0');
            ph   <= '0';
            neg  <= '0';
        elsif rising_edge(clk) then
            if ld_b = '1' then
                sreg <= "0000000000000000" & v;
                neg  <= sw(9) and not ph;
            elsif sh_b = '1' then
                sreg <= adj(28 downto 0) & '0';
            end if;
            if clr_k = '1' then
                k <= (others => '0');
            elsif inc_k = '1' then
                k <= k_inc;
            end if;
            if set_ph = '1' then
                ph <= '1';
            end if;
        end if;
    end process;

    ph_o <= ph;
    d3   <= sreg(29 downto 26) or (3 downto 0 => not ph);
    bl3  <= not (ph or neg);

    u_h0 : entity work.seg7_dec port map (d => sreg(17 downto 14), blank => '0', seg => hex0);
    u_h1 : entity work.seg7_dec port map (d => sreg(21 downto 18), blank => '0', seg => hex1);
    u_h2 : entity work.seg7_dec port map (d => sreg(25 downto 22), blank => '0', seg => hex2);
    u_h3 : entity work.seg7_dec port map (d => d3,                 blank => bl3, seg => hex3);
end architecture rtl;
