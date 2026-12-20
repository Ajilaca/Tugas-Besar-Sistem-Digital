-- Bagian 1-8: backbone Tiny ResNet-8 (conv1 + 3 residual block + Global Average Pooling).
--
-- Satu "mesin konvolusi" sekuensial menjalankan 9 pass dari tabel PASS_TAB (backbone_const_pkg):
--   pass 0       : Stage 1  conv1 3x3 (1->4) + ReLU                         (bagian 1)
--   pass 1-2     : Stage 2  conv 3x3 + ReLU, conv 3x3, + x, ReLU            (bagian 2-3)
--   pass 3-5     : Stage 3  shortcut 1x1 s2, conv 3x3 s2 + ReLU, conv 3x3, +, ReLU   (bagian 4-5)
--   pass 6-8     : Stage 4  idem dengan 16 channel                          (bagian 6-7)
--   pass 8 juga  : GAP = jumlah 9 piksel tiap channel (fc.weight sudah /9)  (bagian 8)
-- BatchNorm sudah dilipat ke bobot dan bias saat training, jadi tidak ada blok BN.
--
-- Untuk setiap piksel output (o, oy, ox):
--   acc = bias[o] << 7
--   untuk c, ky, kx: iy = oy*s - pad + ky, ix = ox*s - pad + kx
--        bila (iy, ix) di dalam gambar dan input /= 0: acc += input[c][iy][ix] * w[o][c][ky][kx]
--   v = clamp((acc + 64) >> 7) (+ ReLU), bila pass residual: v = clamp(ReLU(v + residual))
-- Padding tidak disimpan di RAM: alamat di luar gambar langsung dilewati (nilainya 0).
-- Input bernilai 0 juga dilewati (hasil kali 0), sehingga lebih cepat tanpa mengubah hasil.
-- Hasil identik bit demi bit dengan model Python (gen_backbone_vhdl.py / export_q57_gap_sum.py).
--
-- Alamat input = ch_base + pix_base + koff
--   ch_base  = in_base + c*H*H            (ditambah H*H tiap ganti channel)
--   pix_base = (oy*s - pad)*H + ox*s - pad (ditambah s tiap ox, row_step = s*H tiap oy)
--   koff     = ky*H + kx                  (ditambah 1 tiap kx, H-K+1 tiap ky)
-- Semua penjumlahan / penghitung memakai rca_n (full_adder tim), perkalian memakai mul_seq.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.head_types_pkg.all;
use work.backbone_const_pkg.all;

entity resnet_backbone is
    port (
        clk     : in  std_logic;
        rst_n   : in  std_logic;
        start   : in  std_logic;                      -- pulsa 1 clock; gambar diambil saat itu
        image   : in  std_logic_vector(99 downto 0);  -- bit 99 = baris 0 kolom 0, 1 = piksel nyala
        gap     : out gap_vec_t;                      -- 16 nilai sum9 (Q7.7) ke FC (bagian 9)
        pass_no : out std_logic_vector(3 downto 0);   -- pass yang sedang dikerjakan (untuk LED)
        busy    : out std_logic;
        done    : out std_logic                       -- pulsa 1 clock, gap valid
    );
end entity resnet_backbone;

architecture rtl of resnet_backbone is
    type state_t is (S_IDLE, S_PASS, S_PIX, S_BIAS, S_FETCH, S_MUL, S_MULW,
                     S_ROUND, S_RES1, S_RES2, S_WRITE);
    signal st : state_t;

    signal img_r   : std_logic_vector(99 downto 0);
    signal pass_r  : std_logic_vector(3 downto 0);
    signal cfg     : pass_t;

    -- penghitung loop
    signal o, oy, ox, c        : std_logic_vector(3 downto 0);
    signal ky, kx              : std_logic_vector(1 downto 0);
    signal iy, ix, iy0, ix0    : std_logic_vector(4 downto 0);
    signal koff                : std_logic_vector(7 downto 0);
    signal ch_base             : std_logic_vector(10 downto 0);
    signal pix_base, row_base  : std_logic_vector(11 downto 0);
    signal w_row, w_ptr, b_ptr : std_logic_vector(12 downto 0);
    signal out_ptr             : std_logic_vector(10 downto 0);

    -- hasil penjumlah (rca_n)
    signal o_n, oy_n, ox_n, c_n, pass_n : std_logic_vector(3 downto 0);
    signal ky_n, kx_n                   : std_logic_vector(1 downto 0);
    signal iy_n, ix_n, iy0_n, ix0_n     : std_logic_vector(4 downto 0);
    signal koff_b, koff_n               : std_logic_vector(7 downto 0);
    signal ch_base_n                    : std_logic_vector(10 downto 0);
    signal stride12, ch_base12, koff12  : std_logic_vector(11 downto 0);
    signal v_reg13, ram_q13             : std_logic_vector(12 downto 0);
    signal v_reg16                      : std_logic_vector(15 downto 0);
    signal pix_base_n, row_base_n       : std_logic_vector(11 downto 0);
    signal addr_a, addr_b               : std_logic_vector(11 downto 0);
    signal w_ptr_n, b_ptr_n             : std_logic_vector(12 downto 0);
    signal out_ptr_n, waddr, res_addr   : std_logic_vector(10 downto 0);

    -- status loop
    signal kx_last, ky_last, c_last, mac_last : std_logic;
    signal ox_last, oy_last, o_last, pass_last : std_logic;
    signal oob, iy_eq, ix_eq : std_logic;

    -- memori
    signal rom_addr : std_logic_vector(12 downto 0);
    signal rom_q    : std_logic_vector(11 downto 0);
    signal ram_we   : std_logic;
    signal raddr    : std_logic_vector(10 downto 0);
    signal ram_q    : std_logic_vector(11 downto 0);
    signal img_q    : std_logic;

    -- datapath MAC
    signal act       : std_logic_vector(11 downto 0);
    signal act_zero  : std_logic;
    signal mul_start, mul_done : std_logic;
    signal mul_x     : std_logic_vector(13 downto 0);
    signal prod      : std_logic_vector(25 downto 0);
    signal acc, acc_n, acc_rnd : std_logic_vector(25 downto 0);
    signal bias_q14  : std_logic_vector(25 downto 0);
    signal v_reg     : std_logic_vector(11 downto 0);
    signal v_conv    : std_logic_vector(11 downto 0);
    signal res_sum   : std_logic_vector(12 downto 0);
    signal v_res     : std_logic_vector(11 downto 0);

    -- GAP (bagian 8)
    signal gap_acc, gap_sum : std_logic_vector(15 downto 0);
    signal gap_r            : gap_vec_t;

    constant ZERO12 : std_logic_vector(11 downto 0) := (others => '0');
    constant MAX12  : std_logic_vector(11 downto 0) := "011111111111";   -- +2047
    constant MIN12  : std_logic_vector(11 downto 0) := "100000000000";   -- -2048
begin
    cfg <= PASS_TAB(to_integer(unsigned(pass_r)));

    ---------------------------------------------------------------- penghitung (semua rca_n)
    inc_kx : entity work.rca_n generic map (N => 2)
        port map (a => kx, b => "00", cin => '1', sum => kx_n, cout => open, overflow => open);
    inc_ky : entity work.rca_n generic map (N => 2)
        port map (a => ky, b => "00", cin => '1', sum => ky_n, cout => open, overflow => open);
    inc_c : entity work.rca_n generic map (N => 4)
        port map (a => c, b => "0000", cin => '1', sum => c_n, cout => open, overflow => open);
    inc_ox : entity work.rca_n generic map (N => 4)
        port map (a => ox, b => "0000", cin => '1', sum => ox_n, cout => open, overflow => open);
    inc_oy : entity work.rca_n generic map (N => 4)
        port map (a => oy, b => "0000", cin => '1', sum => oy_n, cout => open, overflow => open);
    inc_o : entity work.rca_n generic map (N => 4)
        port map (a => o, b => "0000", cin => '1', sum => o_n, cout => open, overflow => open);
    inc_pass : entity work.rca_n generic map (N => 4)
        port map (a => pass_r, b => "0000", cin => '1', sum => pass_n, cout => open, overflow => open);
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

    stride12 <= "0000000" & cfg.stride;
    ch_base12 <= '0' & ch_base;
    koff12    <= "0000" & koff;
    v_reg13   <= v_reg(11) & v_reg;
    ram_q13   <= ram_q(11) & ram_q;
    v_reg16   <= "0000" & v_reg;
    add_pixb : entity work.rca_n generic map (N => 12)
        port map (a => pix_base, b => stride12, cin => '0', sum => pix_base_n, cout => open, overflow => open);
    add_rowb : entity work.rca_n generic map (N => 12)
        port map (a => row_base, b => cfg.row_step, cin => '0', sum => row_base_n, cout => open, overflow => open);

    -- alamat input = ch_base + pix_base + koff (12 bit two's complement, 11 bit bawah dipakai)
    add_addr1 : entity work.rca_n generic map (N => 12)
        port map (a => ch_base12, b => pix_base, cin => '0', sum => addr_a, cout => open, overflow => open);
    add_addr2 : entity work.rca_n generic map (N => 12)
        port map (a => addr_a, b => koff12, cin => '0', sum => addr_b, cout => open, overflow => open);

    inc_wptr : entity work.rca_n generic map (N => 13)
        port map (a => w_ptr, b => (others => '0'), cin => '1', sum => w_ptr_n, cout => open, overflow => open);
    inc_bptr : entity work.rca_n generic map (N => 13)
        port map (a => b_ptr, b => (others => '0'), cin => '1', sum => b_ptr_n, cout => open, overflow => open);
    inc_optr : entity work.rca_n generic map (N => 11)
        port map (a => out_ptr, b => (others => '0'), cin => '1', sum => out_ptr_n, cout => open, overflow => open);
    add_waddr : entity work.rca_n generic map (N => 11)
        port map (a => cfg.out_base, b => out_ptr, cin => '0', sum => waddr, cout => open, overflow => open);
    add_raddr : entity work.rca_n generic map (N => 11)
        port map (a => cfg.res_base, b => out_ptr, cin => '0', sum => res_addr, cout => open, overflow => open);

    kx_last   <= '1' when kx = cfg.k_m1 else '0';
    ky_last   <= '1' when ky = cfg.k_m1 else '0';
    c_last    <= '1' when c = cfg.cin_m1 else '0';
    mac_last  <= kx_last and ky_last and c_last;
    ox_last   <= '1' when ox = cfg.hout_m1 else '0';
    oy_last   <= '1' when oy = cfg.hout_m1 else '0';
    o_last    <= '1' when o = cfg.cout_m1 else '0';
    pass_last <= '1' when to_integer(unsigned(pass_r)) = N_PASS - 1 else '0';

    -- di luar gambar (padding): koordinat negatif atau = H (koordinat terbesar yang mungkin adalah H)
    iy_eq <= '1' when iy = cfg.h_in else '0';
    ix_eq <= '1' when ix = cfg.h_in else '0';
    oob   <= iy(4) or ix(4) or iy_eq or ix_eq;

    ---------------------------------------------------------------- memori
    rom_addr <= b_ptr when st = S_PIX else w_ptr;
    rom_u : entity work.weight_rom port map (clk => clk, addr => rom_addr, q => rom_q);

    raddr  <= res_addr when st = S_RES1 else addr_b(10 downto 0);
    ram_we <= '1' when st = S_WRITE else '0';
    ram_u : entity work.fmap_ram
        port map (clk => clk, we => ram_we, waddr => waddr, wdata => v_reg, raddr => raddr, q => ram_q);

    -- piksel gambar switch untuk pass 0 (alamat 0..99 = baris*10 + kolom), diregister seperti RAM
    process (clk)
        variable b : std_logic;
    begin
        if rising_edge(clk) then
            b := '0';
            for n in 0 to 99 loop
                if addr_b(10 downto 0) = std_logic_vector(to_unsigned(n, 11)) then
                    b := img_r(99 - n);
                end if;
            end loop;
            img_q <= b;
        end if;
    end process;

    ---------------------------------------------------------------- datapath MAC
    act      <= ("0000" & img_q & "0000000") when cfg.src_img = '1' else ram_q;   -- piksel 1 = 128 (1.0)
    act_zero <= '1' when act = ZERO12 else '0';
    mul_x    <= act(11) & act(11) & act;
    mul_start <= '1' when st = S_MUL and act_zero = '0' else '0';

    mul_u : entity work.mul_seq
        port map (clk => clk, rst_n => rst_n, start => mul_start, w => rom_q, x => mul_x,
                  prod => prod, busy => open, done => mul_done);

    add_acc : entity work.rca_n generic map (N => 26)
        port map (a => acc, b => prod, cin => '0', sum => acc_n, cout => open, overflow => open);
    add_rnd : entity work.rca_n generic map (N => 26)        -- acc + 64 (pembulatan sebelum >> 7)
        port map (a => acc, b => "00000000000000000001000000", cin => '0', sum => acc_rnd,
                  cout => open, overflow => open);

    bias_q14 <= (25 downto 19 => rom_q(11)) & rom_q & "0000000";

    -- (acc + 64) >> 7, ReLU (bila pass memakai ReLU), jenuh ke [-2048, 2047]
    process (acc_rnd, cfg)
        variable q : std_logic_vector(18 downto 0);
    begin
        q := acc_rnd(25 downto 7);
        if q(18) = '1' and cfg.relu = '1' then
            v_conv <= ZERO12;
        elsif q(18 downto 11) = "00000000" or q(18 downto 11) = "11111111" then
            v_conv <= q(11 downto 0);
        elsif q(18) = '1' then
            v_conv <= MIN12;
        else
            v_conv <= MAX12;
        end if;
    end process;

    -- residual: ReLU(v + shortcut), jenuh ke 2047
    add_res : entity work.rca_n generic map (N => 13)
        port map (a => v_reg13, b => ram_q13, cin => '0', sum => res_sum,
                  cout => open, overflow => open);
    v_res <= ZERO12 when res_sum(12) = '1' else
             MAX12  when res_sum(11) = '1' else
             res_sum(11 downto 0);

    -- GAP: jumlah 9 keluaran pass terakhir per channel (selalu >= 0 karena ReLU)
    add_gap : entity work.rca_n generic map (N => 16)
        port map (a => gap_acc, b => v_reg16, cin => '0', sum => gap_sum, cout => open, overflow => open);

    ---------------------------------------------------------------- FSM
    process (clk, rst_n)
        -- maju ke langkah MAC berikutnya (kx, lalu ky, lalu c)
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
                st <= S_ROUND;
            else
                st <= S_FETCH;
            end if;
        end procedure;
    begin
        if rst_n = '0' then
            st <= S_IDLE; done <= '0';
            img_r <= (others => '0'); pass_r <= (others => '0');
            o <= (others => '0'); oy <= (others => '0'); ox <= (others => '0'); c <= (others => '0');
            ky <= "00"; kx <= "00";
            iy <= (others => '0'); ix <= (others => '0'); iy0 <= (others => '0'); ix0 <= (others => '0');
            koff <= (others => '0'); ch_base <= (others => '0');
            pix_base <= (others => '0'); row_base <= (others => '0');
            w_row <= (others => '0'); w_ptr <= (others => '0'); b_ptr <= (others => '0');
            out_ptr <= (others => '0'); acc <= (others => '0'); v_reg <= (others => '0');
            gap_acc <= (others => '0'); gap_r <= (others => (others => '0'));
        elsif rising_edge(clk) then
            done <= '0';
            case st is
                when S_IDLE =>
                    if start = '1' then
                        img_r  <= image;
                        pass_r <= (others => '0');
                        st     <= S_PASS;
                    end if;

                when S_PASS =>                      -- awal satu lapisan konvolusi
                    o <= (others => '0'); oy <= (others => '0'); ox <= (others => '0');
                    out_ptr  <= (others => '0');
                    w_row    <= cfg.w_base;
                    b_ptr    <= cfg.b_base;
                    row_base <= cfg.row_init;
                    pix_base <= cfg.row_init;
                    iy0 <= cfg.pad_neg; ix0 <= cfg.pad_neg;
                    gap_acc <= (others => '0');
                    st <= S_PIX;

                when S_PIX =>                       -- awal satu piksel output; ROM membaca bias[o]
                    c <= (others => '0'); ky <= "00"; kx <= "00";
                    koff    <= (others => '0');
                    ch_base <= cfg.in_base;
                    iy <= iy0; ix <= ix0;
                    w_ptr <= w_row;
                    st <= S_BIAS;

                when S_BIAS =>                      -- acc = bias << 7
                    acc <= bias_q14;
                    st  <= S_FETCH;

                when S_FETCH =>                     -- RAM/ROM membaca input dan bobot
                    if oob = '1' then
                        next_mac;                   -- padding: nilainya 0, lewati
                    else
                        st <= S_MUL;
                    end if;

                when S_MUL =>                       -- data siap; mulai kali bila input /= 0
                    if act_zero = '1' then
                        next_mac;
                    else
                        st <= S_MULW;
                    end if;

                when S_MULW =>
                    if mul_done = '1' then
                        acc <= acc_n;               -- acc += input * bobot
                        next_mac;
                    end if;

                when S_ROUND =>
                    v_reg <= v_conv;
                    if cfg.res_en = '1' then
                        st <= S_RES1;
                    else
                        st <= S_WRITE;
                    end if;

                when S_RES1 =>                      -- RAM membaca nilai shortcut
                    st <= S_RES2;

                when S_RES2 =>
                    v_reg <= v_res;
                    st    <= S_WRITE;

                when S_WRITE =>                     -- simpan v_reg ke RAM, maju ke piksel berikutnya
                    out_ptr <= out_ptr_n;
                    if cfg.gap_en = '1' then
                        gap_acc <= gap_sum;
                    end if;
                    st <= S_PIX;
                    if ox_last = '0' then
                        ox <= ox_n; ix0 <= ix0_n; pix_base <= pix_base_n;
                    else
                        ox <= (others => '0'); ix0 <= cfg.pad_neg;
                        if oy_last = '0' then
                            oy <= oy_n; iy0 <= iy0_n;
                            row_base <= row_base_n; pix_base <= row_base_n;
                        else                        -- satu channel output selesai
                            oy <= (others => '0'); iy0 <= cfg.pad_neg;
                            row_base <= cfg.row_init; pix_base <= cfg.row_init;
                            w_row <= w_ptr;         -- bobot channel berikutnya tepat setelahnya
                            b_ptr <= b_ptr_n;
                            if cfg.gap_en = '1' then
                                gap_acc <= (others => '0');
                                if gap_sum(15 downto 13) = "000" then
                                    gap_r(to_integer(unsigned(o))) <= gap_sum(13 downto 0);
                                else
                                    gap_r(to_integer(unsigned(o))) <= "01111111111111";   -- jenuh 8191
                                end if;
                            end if;
                            if o_last = '0' then
                                o <= o_n;
                            elsif pass_last = '0' then
                                pass_r <= pass_n;
                                st <= S_PASS;
                            else
                                done <= '1';
                                st   <= S_IDLE;
                            end if;
                        end if;
                    end if;
            end case;
        end if;
    end process;

    gap     <= gap_r;
    pass_no <= pass_r;
    busy    <= '0' when st = S_IDLE else '1';
end architecture rtl;
