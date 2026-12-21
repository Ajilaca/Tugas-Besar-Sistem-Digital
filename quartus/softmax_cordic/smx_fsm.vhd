-- FSM tunggal 14 state: input, konversi BCD, reduksi ln2, CORDIC hiperbolik, akumulasi, dan pembagian CORDIC linear.
library ieee;
use ieee.std_logic_1164.all;

entity smx_fsm is
    port (
        clk     : in  std_logic;
        rst_n   : in  std_logic;
        key1_p  : in  std_logic;
        full    : in  std_logic;
        ge      : in  std_logic;
        qz      : in  std_logic;
        jl      : in  std_logic;
        j0      : in  std_logic;
        il      : in  std_logic;
        m       : in  std_logic;
        kl      : in  std_logic;
        ph      : in  std_logic;
        wr_x    : out std_logic;
        inc_cnt : out std_logic;
        sel_r   : out std_logic;
        ld_r    : out std_logic;
        sel_q   : out std_logic_vector(1 downto 0);
        ld_q    : out std_logic;
        clr_j   : out std_logic;
        inc_j   : out std_logic;
        selx    : out std_logic_vector(1 downto 0);
        sely    : out std_logic_vector(1 downto 0);
        selz    : out std_logic_vector(1 downto 0);
        ld_x    : out std_logic;
        ld_y    : out std_logic;
        ld_z    : out std_logic;
        clr_i   : out std_logic;
        inc_i   : out std_logic;
        set_h   : out std_logic;
        set_l   : out std_logic;
        sel_e   : out std_logic;
        ld_e    : out std_logic;
        sel_s   : out std_logic;
        ld_s    : out std_logic;
        ld_e0   : out std_logic;
        ld_out  : out std_logic;
        ld_b    : out std_logic;
        sh_b    : out std_logic;
        clr_k   : out std_logic;
        inc_k   : out std_logic;
        set_ph  : out std_logic;
        busy    : out std_logic;
        done    : out std_logic
    );
end entity smx_fsm;

architecture rtl of smx_fsm is
    type state_t is (S_LOAD, S_BCDL, S_BCDS, S_INIT, S_DIFF, S_RED, S_HSET, S_ITER, S_EXP, S_SHIFT, S_ACC, S_DSET, S_PCT, S_DONE);
    signal st, st_nx : state_t;
begin
    process (clk, rst_n)
    begin
        if rst_n = '0' then
            st <= S_LOAD;
        elsif rising_edge(clk) then
            st <= st_nx;
        end if;
    end process;

    process (st, key1_p, full, ge, qz, jl, j0, il, m, kl, ph)
    begin
        st_nx   <= st;
        wr_x    <= '0'; inc_cnt <= '0';
        sel_r   <= '0'; ld_r    <= '0';
        sel_q   <= "00"; ld_q   <= '0';
        clr_j   <= '0'; inc_j   <= '0';
        selx    <= "00"; sely   <= "00"; selz <= "00";
        ld_x    <= '0'; ld_y    <= '0'; ld_z  <= '0';
        clr_i   <= '0'; inc_i   <= '0';
        set_h   <= '0'; set_l   <= '0';
        sel_e   <= '0'; ld_e    <= '0';
        sel_s   <= '0'; ld_s    <= '0'; ld_e0 <= '0';
        ld_out  <= '0';
        ld_b    <= '0'; sh_b <= '0'; clr_k <= '0'; inc_k <= '0'; set_ph <= '0';
        busy    <= '1'; done    <= '0';

        case st is
            when S_LOAD =>
                busy <= '0';
                if full = '1' then
                    st_nx <= S_INIT;
                elsif key1_p = '1' then
                    wr_x <= '1'; inc_cnt <= '1';
                    st_nx <= S_BCDL;
                end if;

            when S_BCDL =>
                ld_b <= '1'; clr_k <= '1';
                st_nx <= S_BCDS;

            when S_BCDS =>
                sh_b <= '1';
                if kl = '1' then
                    if ph = '1' then
                        st_nx <= S_DONE;
                    else
                        st_nx <= S_LOAD;
                    end if;
                else
                    inc_k <= '1';
                end if;

            when S_INIT =>
                clr_j <= '1';
                sel_s <= '0'; ld_s <= '1';
                st_nx <= S_DIFF;

            when S_DIFF =>
                sel_r <= '0'; ld_r <= '1';
                sel_q <= "00"; ld_q <= '1';
                st_nx <= S_RED;

            when S_RED =>
                if ge = '1' then
                    sel_r <= '1'; ld_r <= '1';
                    sel_q <= "01"; ld_q <= '1';
                else
                    st_nx <= S_HSET;
                end if;

            when S_HSET =>
                selx <= "00"; sely <= "00"; selz <= "00";
                ld_x <= '1'; ld_y <= '1'; ld_z <= '1';
                clr_i <= '1'; set_h <= '1';
                st_nx <= S_ITER;

            when S_ITER =>
                selx <= "10"; sely <= "10"; selz <= "10";
                ld_x <= not m; ld_y <= '1'; ld_z <= '1';
                inc_i <= '1';
                if il = '1' then
                    if m = '1' then
                        st_nx <= S_PCT;
                    else
                        st_nx <= S_EXP;
                    end if;
                end if;

            when S_EXP =>
                sel_e <= '0'; ld_e <= '1';
                st_nx <= S_SHIFT;

            when S_SHIFT =>
                if qz = '0' then
                    sel_e <= '1'; ld_e <= '1';
                    sel_q <= "10"; ld_q <= '1';
                else
                    st_nx <= S_ACC;
                end if;

            when S_ACC =>
                sel_s <= '1'; ld_s <= '1';
                ld_e0 <= j0;
                if jl = '1' then
                    st_nx <= S_DSET;
                else
                    inc_j <= '1';
                    st_nx <= S_DIFF;
                end if;

            when S_DSET =>
                selx <= "01"; sely <= "01"; selz <= "01";
                ld_x <= '1'; ld_y <= '1'; ld_z <= '1';
                clr_i <= '1'; set_l <= '1';
                st_nx <= S_ITER;

            when S_PCT =>
                ld_out <= '1'; set_ph <= '1';
                st_nx <= S_BCDL;

            when S_DONE =>
                busy <= '0'; done <= '1';
        end case;
    end process;
end architecture rtl;
