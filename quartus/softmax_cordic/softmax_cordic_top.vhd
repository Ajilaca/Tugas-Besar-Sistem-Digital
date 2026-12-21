-- Top-level DE1: input 10 nilai dari SW + KEY1, hitung softmax p[0] dengan CORDIC, tampilkan di HEX3..0, KEY0 reset.
library ieee;
use ieee.std_logic_1164.all;
use work.smx_pkg.all;

entity softmax_cordic_top is
    port (
        CLOCK_50 : in  std_logic;
        KEY      : in  std_logic_vector(3 downto 0);
        SW       : in  std_logic_vector(9 downto 0);
        HEX0     : out std_logic_vector(6 downto 0);
        HEX1     : out std_logic_vector(6 downto 0);
        HEX2     : out std_logic_vector(6 downto 0);
        HEX3     : out std_logic_vector(6 downto 0);
        LEDR     : out std_logic_vector(9 downto 0);
        LEDG     : out std_logic_vector(7 downto 0)
    );
end entity softmax_cordic_top;

architecture structural of softmax_cordic_top is
    signal rst_n, key1_p, full                     : std_logic;
    signal wr_x, inc_cnt                           : std_logic;
    signal cnt                                     : std_logic_vector(3 downto 0);
    signal xr                                      : x_array_t;
    signal xmax                                    : std_logic_vector(9 downto 0);
    signal sel_r, ld_r, ld_q, clr_j, inc_j         : std_logic;
    signal sel_q, selx, sely, selz                 : std_logic_vector(1 downto 0);
    signal ld_x, ld_y, ld_z, clr_i, inc_i          : std_logic;
    signal set_h, set_l, sel_e, ld_e, sel_s, ld_s  : std_logic;
    signal ld_e0, ld_out, busy, done               : std_logic;
    signal ge, qz, jl, j0, il, m                   : std_logic;
    signal kl, ph, ld_b, sh_b, clr_k, inc_k, set_ph : std_logic;
    signal p                                       : std_logic_vector(13 downto 0);
begin
    rst_n <= KEY(0);

    u_in : entity work.smx_input
        port map (clk => CLOCK_50, rst_n => rst_n, key1_n => KEY(1), sw => SW,
                  wr_x => wr_x, inc_cnt => inc_cnt, key1_p => key1_p, full => full,
                  cnt_o => cnt, x_o => xr, xmax_o => xmax);

    u_fsm : entity work.smx_fsm
        port map (clk => CLOCK_50, rst_n => rst_n, key1_p => key1_p, full => full,
                  ge => ge, qz => qz, jl => jl, j0 => j0, il => il, m => m, kl => kl, ph => ph,
                  wr_x => wr_x, inc_cnt => inc_cnt, sel_r => sel_r, ld_r => ld_r,
                  sel_q => sel_q, ld_q => ld_q, clr_j => clr_j, inc_j => inc_j,
                  selx => selx, sely => sely, selz => selz, ld_x => ld_x, ld_y => ld_y, ld_z => ld_z,
                  clr_i => clr_i, inc_i => inc_i, set_h => set_h, set_l => set_l,
                  sel_e => sel_e, ld_e => ld_e, sel_s => sel_s, ld_s => ld_s, ld_e0 => ld_e0,
                  ld_out => ld_out, ld_b => ld_b, sh_b => sh_b, clr_k => clr_k, inc_k => inc_k,
                  set_ph => set_ph, busy => busy, done => done);

    u_dp : entity work.smx_datapath
        port map (clk => CLOCK_50, rst_n => rst_n, x_in => xr, xmax => xmax,
                  sel_r => sel_r, ld_r => ld_r, sel_q => sel_q, ld_q => ld_q,
                  clr_j => clr_j, inc_j => inc_j, selx => selx, sely => sely, selz => selz,
                  ld_x => ld_x, ld_y => ld_y, ld_z => ld_z, clr_i => clr_i, inc_i => inc_i,
                  set_h => set_h, set_l => set_l, sel_e => sel_e, ld_e => ld_e,
                  sel_s => sel_s, ld_s => ld_s, ld_e0 => ld_e0, ld_out => ld_out,
                  ge => ge, qz => qz, jl => jl, j0 => j0, il => il, m_o => m, p_o => p);

    u_disp : entity work.smx_display
        port map (clk => CLOCK_50, rst_n => rst_n, sw => SW, p => p, ld_b => ld_b, sh_b => sh_b,
                  clr_k => clr_k, inc_k => inc_k, set_ph => set_ph, kl => kl, ph_o => ph,
                  hex0 => HEX0, hex1 => HEX1, hex2 => HEX2, hex3 => HEX3);

    LEDR <= SW;
    LEDG <= cnt & '0' & done & busy & full;
end architecture structural;
