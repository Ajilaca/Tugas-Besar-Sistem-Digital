-- Datapath softmax: selisih xmax - x[j], reduksi ln2, CORDIC iteratif 1 tahap (hiperbolik/linear), E, S, E0, dan P.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.smx_pkg.all;

entity smx_datapath is
    port (
        clk    : in  std_logic;
        rst_n  : in  std_logic;
        x_in   : in  x_array_t;
        xmax   : in  std_logic_vector(9 downto 0);
        sel_r  : in  std_logic;
        ld_r   : in  std_logic;
        sel_q  : in  std_logic_vector(1 downto 0);
        ld_q   : in  std_logic;
        clr_j  : in  std_logic;
        inc_j  : in  std_logic;
        selx   : in  std_logic_vector(1 downto 0);
        sely   : in  std_logic_vector(1 downto 0);
        selz   : in  std_logic_vector(1 downto 0);
        ld_x   : in  std_logic;
        ld_y   : in  std_logic;
        ld_z   : in  std_logic;
        clr_i  : in  std_logic;
        inc_i  : in  std_logic;
        set_h  : in  std_logic;
        set_l  : in  std_logic;
        sel_e  : in  std_logic;
        ld_e   : in  std_logic;
        sel_s  : in  std_logic;
        ld_s   : in  std_logic;
        ld_e0  : in  std_logic;
        ld_out : in  std_logic;
        ge     : out std_logic;
        qz     : out std_logic;
        jl     : out std_logic;
        j0     : out std_logic;
        il     : out std_logic;
        m_o    : out std_logic;
        p_o    : out std_logic_vector(13 downto 0)
    );
end entity smx_datapath;

architecture rtl of smx_datapath is
    constant Z21 : std_logic_vector(20 downto 0) := (others => '0');

    signal j, j_inc, i, i_inc     : std_logic_vector(3 downto 0);
    signal q, q_inc, q_dec, q_nx  : std_logic_vector(4 downto 0);
    signal xj                     : std_logic_vector(9 downto 0);
    signal d                      : std_logic_vector(10 downto 0);
    signal ds                     : std_logic_vector(4 downto 0);
    signal r, r_sub, r_nx         : std_logic_vector(20 downto 0);
    signal r_cout                 : std_logic;

    signal x, y, z                : std_logic_vector(20 downto 0);
    signal x_nx, y_nx, z_nx       : std_logic_vector(20 downto 0);
    signal x_it, y_it, z_it       : std_logic_vector(20 downto 0);
    signal neg_r                  : std_logic_vector(20 downto 0);
    signal xsh, ysh, ang          : std_logic_vector(20 downto 0);
    signal sh                     : std_logic_vector(3 downto 0);
    signal m, sub, nsub           : std_logic;

    signal e, e_sum, e_nx         : std_logic_vector(20 downto 0);
    signal s, s_sum, s_nx, e0     : std_logic_vector(20 downto 0);

    signal zs, zs_m               : std_logic_vector(17 downto 0);
    signal p, p_nx                : std_logic_vector(13 downto 0);
    signal xmax11, xj11n          : std_logic_vector(10 downto 0);
    signal ln2_n, r_n             : std_logic_vector(20 downto 0);
    signal ysh_b, xsh_b, ang_b    : std_logic_vector(20 downto 0);
    signal c9999_n                : std_logic_vector(17 downto 0);

    function sx(v : std_logic_vector; n : natural) return std_logic_vector is
    begin
        return std_logic_vector(resize(signed(v), n));
    end function;

    function asr(v : std_logic_vector(20 downto 0); k : std_logic_vector(3 downto 0)) return std_logic_vector is
    begin
        return std_logic_vector(shift_right(signed(v), to_integer(unsigned(k))));
    end function;

    function xr(v : std_logic_vector(20 downto 0); b : std_logic) return std_logic_vector is
    begin
        return v xor (20 downto 0 => b);
    end function;
begin
    xj <= x_in(to_integer(unsigned(j))) when unsigned(j) <= 9 else x_in(0);

    u_d : entity work.rca_n generic map (N => 11)
        port map (a => xmax11, b => xj11n, cin => '1', sum => d, cout => open, overflow => open);

    xmax11  <= sx(xmax, 11);
    xj11n   <= not sx(xj, 11);
    ln2_n   <= not C_LN2;
    r_n     <= not r;
    c9999_n <= not std_logic_vector(to_signed(9999, 18));

    ds <= "10000" when (d(10) or d(9) or d(8) or d(7) or d(6) or d(5) or d(4)) = '1'
          else '0' & d(3 downto 0);

    u_r : entity work.rca_n generic map (N => 21)
        port map (a => r, b => ln2_n, cin => '1', sum => r_sub, cout => r_cout, overflow => open);
    ge   <= r_cout;
    r_nx <= ds & (15 downto 0 => '0') when sel_r = '0' else r_sub;

    u_qi : entity work.rca_n generic map (N => 5)
        port map (a => q, b => "00001", cin => '0', sum => q_inc, cout => open, overflow => open);
    u_qd : entity work.rca_n generic map (N => 5)
        port map (a => q, b => "11111", cin => '0', sum => q_dec, cout => open, overflow => open);
    with sel_q select q_nx <=
        "00000" when "00",
        q_inc   when "01",
        q_dec   when others;
    qz <= '1' when q = "00000" else '0';

    u_j : entity work.rca_n generic map (N => 4)
        port map (a => j, b => "0001", cin => '0', sum => j_inc, cout => open, overflow => open);
    jl <= '1' when j = "1001" else '0';
    j0 <= '1' when j = "0000" else '0';

    u_i : entity work.rca_n generic map (N => 4)
        port map (a => i, b => "0001", cin => '0', sum => i_inc, cout => open, overflow => open);
    il <= '1' when i = "1111" else '0';

    sh   <= lut_sh(m, i);
    ang  <= lut_ang(m, i);
    xsh  <= asr(x, sh);
    ysh  <= asr(y, sh);
    sub  <= not y(20) when m = '1' else z(20);
    nsub <= not sub;
    ysh_b <= xr(ysh, sub);
    xsh_b <= xr(xsh, sub);
    ang_b <= xr(ang, nsub);

    u_x : entity work.rca_n generic map (N => 21)
        port map (a => x, b => ysh_b, cin => sub, sum => x_it, cout => open, overflow => open);
    u_y : entity work.rca_n generic map (N => 21)
        port map (a => y, b => xsh_b, cin => sub, sum => y_it, cout => open, overflow => open);
    u_z : entity work.rca_n generic map (N => 21)
        port map (a => z, b => ang_b, cin => nsub, sum => z_it, cout => open, overflow => open);
    u_nr : entity work.rca_n generic map (N => 21)
        port map (a => Z21, b => r_n, cin => '1', sum => neg_r, cout => open, overflow => open);

    with selx select x_nx <= C_INVK when "00", s when "01", x_it when others;
    with sely select y_nx <= Z21 when "00", e0 when "01", y_it when others;
    with selz select z_nx <= neg_r when "00", Z21 when "01", z_it when others;

    u_e : entity work.rca_n generic map (N => 21)
        port map (a => x, b => y, cin => '0', sum => e_sum, cout => open, overflow => open);
    e_nx <= e_sum when sel_e = '0' else e(20) & e(20 downto 1);

    u_s : entity work.rca_n generic map (N => 21)
        port map (a => s, b => e, cin => '0', sum => s_sum, cout => open, overflow => open);
    s_nx <= Z21 when sel_s = '0' else s_sum;

    zs <= z(20) & z(20 downto 4);
    u_p : entity work.rca_n generic map (N => 18)
        port map (a => zs, b => c9999_n, cin => '1', sum => zs_m, cout => open, overflow => open);
    p_nx <= (others => '0')                          when zs(17) = '1' else
            std_logic_vector(to_unsigned(9999, 14))  when zs_m(17) = '0' else
            zs(13 downto 0);

    process (clk, rst_n)
    begin
        if rst_n = '0' then
            j <= (others => '0'); i <= (others => '0'); q <= (others => '0');
            r <= (others => '0'); x <= (others => '0'); y <= (others => '0'); z <= (others => '0');
            e <= (others => '0'); s <= (others => '0'); e0 <= (others => '0');
            p <= (others => '0'); m <= '0';
        elsif rising_edge(clk) then
            if clr_j = '1' then j <= (others => '0'); elsif inc_j = '1' then j <= j_inc; end if;
            if clr_i = '1' then i <= (others => '0'); elsif inc_i = '1' then i <= i_inc; end if;
            if set_h = '1' then m <= '0'; elsif set_l = '1' then m <= '1'; end if;
            if ld_q = '1' then q <= q_nx; end if;
            if ld_r = '1' then r <= r_nx; end if;
            if ld_x = '1' then x <= x_nx; end if;
            if ld_y = '1' then y <= y_nx; end if;
            if ld_z = '1' then z <= z_nx; end if;
            if ld_e = '1' then e <= e_nx; end if;
            if ld_s = '1' then s <= s_nx; end if;
            if ld_e0 = '1' then e0 <= e; end if;
            if ld_out = '1' then p <= p_nx; end if;
        end if;
    end process;

    m_o <= m;
    p_o <= p;
end architecture rtl;
