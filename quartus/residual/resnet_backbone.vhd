-- Bagian 1-8: backbone Tiny ResNet-8 (conv1 + 3 residual block + Global Average Pooling).
--
-- Disusun dari residual block Brian (branch feat/res) yang sudah diperbaiki dan diparameterkan:
-- 3 stage, masing-masing satu residual_stage_fsm + satu residual_stage_datapath (pengali, akumulator,
-- tabel bobot sendiri). Tiap stage menjalankan 3 pass dari PASS_TAB (backbone_const_pkg):
--   stage 1 (10x10): pass 0 conv1 3x3 (1->4) + ReLU                                (bagian 1)
--                    pass 1-2 layer1: conv 3x3 + ReLU, conv 3x3, + x, ReLU          (bagian 2-3)
--   stage 2 (5x5)  : pass 3-5 layer2: shortcut 1x1 s2, conv 3x3 s2 + ReLU, conv 3x3, +, ReLU (bagian 4-5)
--   stage 3 (3x3)  : pass 6-8 layer3: idem dengan 16 channel                          (bagian 6-7)
--                    pass 8 juga: GAP = jumlah 9 piksel tiap channel (fc.weight sudah /9) (bagian 8)
-- Stage 2 mulai saat stage 1 selesai, stage 3 saat stage 2 selesai. Ketiganya memakai satu fmap_reg
-- bersama; alamat, data, dan write enable dipilih dari stage yang sedang aktif.
-- BatchNorm sudah dilipat ke bobot dan bias saat training, jadi tidak ada blok BN.
--
-- Untuk setiap piksel output (o, oy, ox):
--   acc' = bias[o] << 5
--   untuk c, ky, kx: iy = oy*s - pad + ky, ix = ox*s - pad + kx
--        bila (iy, ix) di dalam gambar dan input q /= 0: acc' += q * w[o][c][ky][kx]
--   v = clamp((acc' + 16) >> 5) (+ ReLU), bila pass residual: v = clamp(ReLU(v + residual))
--   (q = isi fmap 8 bit Q3.5, nilai Q5.7 = q << 2, jadi ini sama persis dengan (acc + 64) >> 7)
-- Padding tidak disimpan: alamat di luar gambar langsung dilewati (nilainya 0).
-- Tanpa blok memori M4K:
--   bobot   : weight_const.vhd, konstanta di logika (LUT), satu tabel per stage
--   fmap    : fmap_reg.vhd, 800 register 8 bit. Nilai Q5.7 disimpan sebagai Q3.5:
--             simpan = clamp((v + 2) >> 2, -128, 127), dibaca kembali sebagai simpan << 2.
--             Dua daerah (A = 0, B = 400); pass residual menimpa daerah shortcut (in-place).
--   GAP memakai v 12 bit langsung (tidak lewat register feature map).
-- Hasil identik bit demi bit dengan model Python (gen_backbone_vhdl.py, simpan8 di gen_head_vhdl.py).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.head_types_pkg.all;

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

architecture structural of resnet_backbone is
    type addr_arr_t is array (1 to 3) of std_logic_vector(10 downto 0);
    type wa_arr_t   is array (1 to 3) of std_logic_vector(11 downto 0);
    type byte_arr_t is array (1 to 3) of std_logic_vector(7 downto 0);
    type nib_arr_t  is array (1 to 3) of std_logic_vector(3 downto 0);
    type gap_arr_t  is array (1 to 3) of gap_vec_t;

    signal st_start, st_busy, st_done, st_we : std_logic_vector(1 to 3);
    signal st_src, st_relu, st_zero          : std_logic_vector(1 to 3);
    signal st_ldb, st_mst, st_mdn, st_acc    : std_logic_vector(1 to 3);
    signal st_vld, st_rld, st_gadd, st_glast : std_logic_vector(1 to 3);
    signal st_raddr, st_waddr                : addr_arr_t;
    signal st_waddr_w                        : wa_arr_t;
    signal st_wdata                          : byte_arr_t;
    signal st_pass, st_gidx                  : nib_arr_t;
    signal st_gap                            : gap_arr_t;

    signal img_r    : std_logic_vector(99 downto 0);
    signal img_q    : std_logic;
    signal raddr    : std_logic_vector(10 downto 0);
    signal waddr    : std_logic_vector(10 downto 0);
    signal fm_wdata : std_logic_vector(7 downto 0);
    signal fm_we    : std_logic;
    signal fm_q8    : std_logic_vector(7 downto 0);
    signal any_busy : std_logic;
begin
    -- st_done(1/2): clock perpindahan ke stage berikutnya, tetap dihitung sibuk
    any_busy <= st_busy(1) or st_busy(2) or st_busy(3) or st_done(1) or st_done(2);

    -- gambar diambil saat start (hanya bila backbone tidak sedang bekerja)
    process (clk, rst_n)
    begin
        if rst_n = '0' then
            img_r <= (others => '0');
        elsif rising_edge(clk) then
            if start = '1' and any_busy = '0' then
                img_r <= image;
            end if;
        end if;
    end process;

    -- urutan stage: 1 -> 2 -> 3
    st_start(1) <= start and not any_busy;
    st_start(2) <= st_done(1);
    st_start(3) <= st_done(2);

    ---------------------------------------------------------------- 3 stage (FSM + datapath)
    g_stage : for s in 1 to 3 generate
        fsm_u : entity work.residual_stage_fsm generic map (STAGE => s)
            port map (clk => clk, rst_n => rst_n, start => st_start(s),
                      act_zero => st_zero(s), mul_done => st_mdn(s),
                      busy => st_busy(s), done => st_done(s), pass_no => st_pass(s),
                      raddr => st_raddr(s), waddr => st_waddr(s), fm_we => st_we(s),
                      w_addr => st_waddr_w(s), src_img => st_src(s), relu => st_relu(s),
                      acc_load_bias => st_ldb(s), mul_start => st_mst(s), acc_en => st_acc(s),
                      v_load => st_vld(s), res_load => st_rld(s),
                      gap_add => st_gadd(s), gap_last => st_glast(s), gap_idx => st_gidx(s));

        dp_u : entity work.residual_stage_datapath generic map (STAGE => s)
            port map (clk => clk, rst_n => rst_n, w_addr => st_waddr_w(s),
                      src_img => st_src(s), img_q => img_q, fm_q8 => fm_q8, act_zero => st_zero(s),
                      acc_load_bias => st_ldb(s), mul_start => st_mst(s), mul_done => st_mdn(s),
                      acc_en => st_acc(s), relu => st_relu(s), v_load => st_vld(s), res_load => st_rld(s),
                      gap_add => st_gadd(s), gap_last => st_glast(s), gap_idx => st_gidx(s),
                      fm_wdata => st_wdata(s), gap => st_gap(s));
    end generate;

    ---------------------------------------------------------------- feature map bersama
    -- hanya satu stage aktif pada satu waktu
    raddr    <= st_raddr(1) when st_busy(1) = '1' else
                st_raddr(2) when st_busy(2) = '1' else st_raddr(3);
    waddr    <= st_waddr(1) when st_busy(1) = '1' else
                st_waddr(2) when st_busy(2) = '1' else st_waddr(3);
    fm_wdata <= st_wdata(1) when st_busy(1) = '1' else
                st_wdata(2) when st_busy(2) = '1' else st_wdata(3);
    fm_we    <= st_we(1) or st_we(2) or st_we(3);

    fm_u : entity work.fmap_reg
        port map (clk => clk, we => fm_we, waddr => waddr, wdata => fm_wdata, raddr => raddr, q => fm_q8);

    -- piksel gambar switch untuk pass 0 (alamat 0..99 = baris*10 + kolom), diregister seperti fmap.
    -- Hanya stage 1 yang membaca gambar.
    process (clk)
        variable b : std_logic;
    begin
        if rising_edge(clk) then
            b := '0';
            for n in 0 to 99 loop
                if st_raddr(1) = std_logic_vector(to_unsigned(n, 11)) then
                    b := img_r(99 - n);
                end if;
            end loop;
            img_q <= b;
        end if;
    end process;

    gap     <= st_gap(3);
    pass_no <= st_pass(1) when st_busy(1) = '1' else
               st_pass(2) when st_busy(2) = '1' else st_pass(3);
    busy    <= any_busy;
    done    <= st_done(3);
end architecture structural;
