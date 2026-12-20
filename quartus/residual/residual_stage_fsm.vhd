-- FSM satu stage residual (dipasang 3 kali di resnet_backbone, STAGE = 1, 2, 3).
-- Berasal dari FSM Brian (layer1_conv1_fsm): state IDLE -> INIT_OUT -> MUL_START -> MUL_WAIT -> WRITE_OUT,
-- loop out_ch / out_row / out_col / in_ch / k_row / k_col, dan deteksi padding.
-- Perbaikan:
--   * diparameterkan: satu entity untuk semua layer; tiap stage menjalankan 3 pass dari PASS_TAB
--     (stage 1: conv1, layer1.conv1, layer1.conv2; stage 2: layer2.shortcut, .conv1, .conv2;
--      stage 3: layer3.shortcut, .conv1, .conv2 + GAP). Ukuran, channel, stride, kernel 1x1/3x3,
--     ReLU, residual dan alamat feature map diambil dari tabel, bukan disalin per layer;
--   * alamat feature map linear di fmap_reg bersama: ch_base + pix_base + koff (lihat resnet_backbone);
--   * stride 2 dan shortcut 1x1 didukung; perkalian dengan input 0 (padding atau nilai 0) dilewati;
--   * state tambahan: BIAS (akumulator = bias), ROUND (pembulatan + ReLU), RES_READ / RES_ADD
--     (baca shortcut lalu jumlahkan), dan semua penghitung memakai rca_n (full_adder tim).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.backbone_const_pkg.all;

entity residual_stage_fsm is
    generic (STAGE : integer range 1 to 3 := 1);
    port (
        clk           : in  std_logic;
        rst_n         : in  std_logic;
        start         : in  std_logic;                      -- pulsa 1 clock
        act_zero      : in  std_logic;                      -- dari datapath: input = 0
        mul_done      : in  std_logic;
        busy          : out std_logic;
        done          : out std_logic;                      -- pulsa 1 clock, stage selesai
        pass_no       : out std_logic_vector(3 downto 0);   -- nomor pass global (0..8)
        -- ke fmap_reg / gambar
        raddr         : out std_logic_vector(10 downto 0);
        waddr         : out std_logic_vector(10 downto 0);
        fm_we         : out std_logic;
        -- ke datapath
        w_addr        : out std_logic_vector(11 downto 0);
        src_img       : out std_logic;
        relu          : out std_logic;
        acc_load_bias : out std_logic;
        mul_start     : out std_logic;
        acc_en        : out std_logic;
        v_load        : out std_logic;
        res_load      : out std_logic;
        gap_add       : out std_logic;
        gap_last      : out std_logic;
        gap_idx       : out std_logic_vector(3 downto 0)
    );
end entity residual_stage_fsm;

architecture behavioral of residual_stage_fsm is
    type state_t is (S_IDLE, S_INIT_PASS, S_INIT_OUT, S_BIAS, S_FETCH, S_MUL_START, S_MUL_WAIT,
                     S_ROUND, S_RES_READ, S_RES_ADD, S_WRITE_OUT);
    signal state : state_t;

    constant P0 : integer := 3 * (STAGE - 1);                 -- pass global pertama stage ini
    signal lp   : std_logic_vector(1 downto 0);              -- pass lokal 0..2
    signal cfg  : pass_t;

    -- penghitung loop (o = out_ch, oy/ox = out_row/out_col, c = in_ch, ky/kx = k_row/k_col)
    signal o, oy, ox, c        : std_logic_vector(3 downto 0);
    signal ky, kx              : std_logic_vector(1 downto 0);
    signal iy, ix, iy0, ix0    : std_logic_vector(4 downto 0);
    signal koff                : std_logic_vector(7 downto 0);
    signal ch_base             : std_logic_vector(10 downto 0);
    signal pix_base, row_base  : std_logic_vector(11 downto 0);
    signal w_row, w_ptr, b_ptr : std_logic_vector(11 downto 0);
    signal out_ptr             : std_logic_vector(10 downto 0);

    -- hasil penjumlah (rca_n)
    signal o_n, oy_n, ox_n, c_n         : std_logic_vector(3 downto 0);
    signal lp_n, ky_n, kx_n             : std_logic_vector(1 downto 0);
    signal iy_n, ix_n, iy0_n, ix0_n     : std_logic_vector(4 downto 0);
    signal koff_b, koff_n               : std_logic_vector(7 downto 0);
    signal ch_base_n                    : std_logic_vector(10 downto 0);
    signal stride12, ch_base12, koff12  : std_logic_vector(11 downto 0);
    signal pix_base_n, row_base_n       : std_logic_vector(11 downto 0);
    signal addr_a, addr_b               : std_logic_vector(11 downto 0);
    signal w_ptr_n, b_ptr_n             : std_logic_vector(11 downto 0);
    signal out_ptr_n, waddr_i, res_addr : std_logic_vector(10 downto 0);
    signal lp4, p0_4                    : std_logic_vector(3 downto 0);

    -- status loop
    signal kx_last, ky_last, c_last, mac_last : std_logic;
    signal ox_last, oy_last, o_last, pass_last : std_logic;
    signal in_pad_zero, iy_eq, ix_eq : std_logic;
begin
    cfg <= PASS_TAB(P0 + to_integer(unsigned(lp)));

    ---------------------------------------------------------------- penghitung (semua rca_n)
    inc_kx : entity work.rca_n generic map (N => 2)
        port map (a => kx, b => "00", cin => '1', sum => kx_n, cout => open, overflow => open);
    inc_ky : entity work.rca_n generic map (N => 2)
        port map (a => ky, b => "00", cin => '1', sum => ky_n, cout => open, overflow => open);
    inc_lp : entity work.rca_n generic map (N => 2)
        port map (a => lp, b => "00", cin => '1', sum => lp_n, cout => open, overflow => open);
    inc_c : entity work.rca_n generic map (N => 4)
        port map (a => c, b => "0000", cin => '1', sum => c_n, cout => open, overflow => open);
    inc_ox : entity work.rca_n generic map (N => 4)
        port map (a => ox, b => "0000", cin => '1', sum => ox_n, cout => open, overflow => open);
    inc_oy : entity work.rca_n generic map (N => 4)
        port map (a => oy, b => "0000", cin => '1', sum => oy_n, cout => open, overflow => open);
    inc_o : entity work.rca_n generic map (N => 4)
        port map (a => o, b => "0000", cin => '1', sum => o_n, cout => open, overflow => open);
    inc_iy : entity work.rca_n generic map (N => 5)
        port map (a => iy, b => "00000", cin => '1', sum => iy_n, cout => open, overflow => open);
    inc_ix : entity work.rca_n generic map (N => 5)
        port map (a => ix, b => "00000", cin => '1', sum => ix_n, cout => open, overflow => open);
    add_iy0 : entity work.rca_n generic map (N => 5)
        port map (a => iy0, b => cfg.stride, cin => '0', sum => iy0_n, cout => open, overflow => open);
    add_ix0 : entity work.rca_n generic map (N => 5)
        port map (a => ix0, b => cfg.stride, cin => '0', sum => ix0_n, cout => open, overflow => open);

    koff_b <= cfg.koff_row when kx_last = '1' else "00000001";
    add_koff : entity work.rca_n generic map (N => 8)
        port map (a => koff, b => koff_b, cin => '0', sum => koff_n, cout => open, overflow => open);
    add_chb : entity work.rca_n generic map (N => 11)
        port map (a => ch_base, b => cfg.hh, cin => '0', sum => ch_base_n, cout => open, overflow => open);

    stride12  <= "0000000" & cfg.stride;
    ch_base12 <= '0' & ch_base;
    koff12    <= "0000" & koff;
    add_pixb : entity work.rca_n generic map (N => 12)
        port map (a => pix_base, b => stride12, cin => '0', sum => pix_base_n, cout => open, overflow => open);
    add_rowb : entity work.rca_n generic map (N => 12)
        port map (a => row_base, b => cfg.row_step, cin => '0', sum => row_base_n, cout => open, overflow => open);

    -- alamat input = ch_base + pix_base + koff (12 bit two's complement, 11 bit bawah dipakai)
    add_addr1 : entity work.rca_n generic map (N => 12)
        port map (a => ch_base12, b => pix_base, cin => '0', sum => addr_a, cout => open, overflow => open);
    add_addr2 : entity work.rca_n generic map (N => 12)
        port map (a => addr_a, b => koff12, cin => '0', sum => addr_b, cout => open, overflow => open);

    inc_wptr : entity work.rca_n generic map (N => 12)
        port map (a => w_ptr, b => (others => '0'), cin => '1', sum => w_ptr_n, cout => open, overflow => open);
    inc_bptr : entity work.rca_n generic map (N => 12)
        port map (a => b_ptr, b => (others => '0'), cin => '1', sum => b_ptr_n, cout => open, overflow => open);
    inc_optr : entity work.rca_n generic map (N => 11)
        port map (a => out_ptr, b => (others => '0'), cin => '1', sum => out_ptr_n, cout => open, overflow => open);
    add_waddr : entity work.rca_n generic map (N => 11)
        port map (a => cfg.out_base, b => out_ptr, cin => '0', sum => waddr_i, cout => open, overflow => open);
    add_raddr : entity work.rca_n generic map (N => 11)
        port map (a => cfg.res_base, b => out_ptr, cin => '0', sum => res_addr, cout => open, overflow => open);

    -- nomor pass global = P0 + lp (hanya untuk tampilan)
    lp4  <= "00" & lp;
    p0_4 <= std_logic_vector(to_unsigned(P0, 4));
    add_pass : entity work.rca_n generic map (N => 4)
        port map (a => p0_4, b => lp4, cin => '0', sum => pass_no, cout => open, overflow => open);

    kx_last   <= '1' when kx = cfg.k_m1 else '0';
    ky_last   <= '1' when ky = cfg.k_m1 else '0';
    c_last    <= '1' when c = cfg.cin_m1 else '0';
    mac_last  <= kx_last and ky_last and c_last;
    ox_last   <= '1' when ox = cfg.hout_m1 else '0';
    oy_last   <= '1' when oy = cfg.hout_m1 else '0';
    o_last    <= '1' when o = cfg.cout_m1 else '0';
    pass_last <= '1' when lp = "10" else '0';

    -- padding: koordinat input negatif atau = H (koordinat terbesar yang mungkin adalah H)
    iy_eq       <= '1' when iy = cfg.h_in else '0';
    ix_eq       <= '1' when ix = cfg.h_in else '0';
    in_pad_zero <= iy(4) or ix(4) or iy_eq or ix_eq;

    ---------------------------------------------------------------- keluaran ke fmap dan datapath
    w_addr  <= b_ptr when state = S_INIT_OUT else w_ptr;      -- INIT_OUT: tabel membaca bias[o]
    raddr   <= res_addr when state = S_RES_READ else addr_b(10 downto 0);
    waddr   <= waddr_i;
    fm_we   <= '1' when state = S_WRITE_OUT else '0';
    src_img <= cfg.src_img;
    relu    <= cfg.relu;
    gap_idx <= o;

    comb_proc : process (state, act_zero, mul_done, cfg, ox_last, oy_last)
    begin
        acc_load_bias <= '0';
        mul_start     <= '0';
        acc_en        <= '0';
        v_load        <= '0';
        res_load      <= '0';
        gap_add       <= '0';
        gap_last      <= '0';
        case state is
            when S_BIAS      => acc_load_bias <= '1';
            when S_MUL_START => mul_start <= not act_zero;
            when S_MUL_WAIT  => acc_en <= mul_done;
            when S_ROUND     => v_load <= '1';
            when S_RES_ADD   => res_load <= '1';
            when S_WRITE_OUT =>
                gap_add  <= cfg.gap_en;
                gap_last <= ox_last and oy_last;
            when others      => null;
        end case;
    end process comb_proc;

    ---------------------------------------------------------------- FSM
    seq_proc : process (clk, rst_n)
        -- maju ke langkah MAC berikutnya (k_col, lalu k_row, lalu in_ch)
        procedure next_mac is
        begin
            w_ptr <= w_ptr_n;
            if kx_last = '0' then
                kx <= kx_n; ix <= ix_n; koff <= koff_n;
            else
                kx <= "00"; ix <= ix0;
                if ky_last = '0' then
                    ky <= ky_n; iy <= iy_n; koff <= koff_n;
                else
                    ky <= "00"; iy <= iy0; koff <= (others => '0');
                    if c_last = '0' then
                        c <= c_n; ch_base <= ch_base_n;
                    end if;
                end if;
            end if;
            if mac_last = '1' then
                state <= S_ROUND;
            else
                state <= S_FETCH;
            end if;
        end procedure;
    begin
        if rst_n = '0' then
            state <= S_IDLE; done <= '0'; lp <= "00";
            o <= (others => '0'); oy <= (others => '0'); ox <= (others => '0'); c <= (others => '0');
            ky <= "00"; kx <= "00";
            iy <= (others => '0'); ix <= (others => '0'); iy0 <= (others => '0'); ix0 <= (others => '0');
            koff <= (others => '0'); ch_base <= (others => '0');
            pix_base <= (others => '0'); row_base <= (others => '0');
            w_row <= (others => '0'); w_ptr <= (others => '0'); b_ptr <= (others => '0');
            out_ptr <= (others => '0');
        elsif rising_edge(clk) then
            done <= '0';
            case state is
                when S_IDLE =>
                    if start = '1' then
                        lp    <= "00";
                        state <= S_INIT_PASS;
                    end if;

                when S_INIT_PASS =>                  -- awal satu pass (satu lapisan konvolusi)
                    o <= (others => '0'); oy <= (others => '0'); ox <= (others => '0');
                    out_ptr  <= (others => '0');
                    w_row    <= cfg.w_base;
                    b_ptr    <= cfg.b_base;
                    row_base <= cfg.row_init;
                    pix_base <= cfg.row_init;
                    iy0 <= cfg.pad_neg; ix0 <= cfg.pad_neg;
                    state <= S_INIT_OUT;

                when S_INIT_OUT =>                   -- awal satu piksel output
                    c <= (others => '0'); ky <= "00"; kx <= "00";
                    koff    <= (others => '0');
                    ch_base <= cfg.in_base;
                    iy <= iy0; ix <= ix0;
                    w_ptr <= w_row;
                    state <= S_BIAS;

                when S_BIAS =>                       -- datapath: acc' = bias << 5
                    state <= S_FETCH;

                when S_FETCH =>                      -- fmap / tabel bobot membaca input dan bobot
                    if in_pad_zero = '1' then
                        next_mac;                    -- padding: nilainya 0, lewati
                    else
                        state <= S_MUL_START;
                    end if;

                when S_MUL_START =>                  -- mulai kali bila input /= 0
                    if act_zero = '1' then
                        next_mac;
                    else
                        state <= S_MUL_WAIT;
                    end if;

                when S_MUL_WAIT =>
                    if mul_done = '1' then           -- datapath: acc' += input * bobot
                        next_mac;
                    end if;

                when S_ROUND =>                      -- datapath: v = jenuh((acc' + 16) >> 5), ReLU
                    if cfg.res_en = '1' then
                        state <= S_RES_READ;
                    else
                        state <= S_WRITE_OUT;
                    end if;

                when S_RES_READ =>                   -- fmap membaca nilai shortcut
                    state <= S_RES_ADD;

                when S_RES_ADD =>                    -- datapath: v = ReLU(v + shortcut)
                    state <= S_WRITE_OUT;

                when S_WRITE_OUT =>                  -- simpan v (8 bit), maju ke piksel berikutnya
                    out_ptr <= out_ptr_n;
                    state   <= S_INIT_OUT;
                    if ox_last = '0' then
                        ox <= ox_n; ix0 <= ix0_n; pix_base <= pix_base_n;
                    else
                        ox <= (others => '0'); ix0 <= cfg.pad_neg;
                        if oy_last = '0' then
                            oy <= oy_n; iy0 <= iy0_n;
                            row_base <= row_base_n; pix_base <= row_base_n;
                        else                         -- satu channel output selesai
                            oy <= (others => '0'); iy0 <= cfg.pad_neg;
                            row_base <= cfg.row_init; pix_base <= cfg.row_init;
                            w_row <= w_ptr;          -- bobot channel berikutnya tepat setelahnya
                            b_ptr <= b_ptr_n;
                            if o_last = '0' then
                                o <= o_n;
                            elsif pass_last = '0' then
                                lp    <= lp_n;
                                state <= S_INIT_PASS;
                            else
                                done  <= '1';
                                state <= S_IDLE;
                            end if;
                        end if;
                    end if;
            end case;
        end if;
    end process seq_proc;

    busy <= '0' when state = S_IDLE else '1';
end architecture behavioral;
