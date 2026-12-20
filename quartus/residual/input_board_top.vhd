-- Uji input gambar 10x10 lewat 10 switch di board DE1 (Cyclone II EP2C20F484C7).
-- Cara pakai:
--   1. Atur SW9..SW0 = satu baris gambar (SW9 = piksel paling kiri). LEDR menyala = 1, mati = 0.
--   2. Tekan KEY[1] untuk menyimpan baris. HEX0 = nomor baris yang akan diisi (0..9).
--   3. Ulangi sampai 10 baris (baris 0 = paling atas). Setelah penuh LEDG[0] menyala.
--   4. Setelah penuh, seluruh Tiny ResNet-8 langsung dijalankan (sekitar 12 ms):
--        bagian 1-8  (resnet_backbone): conv1, 3 residual block, Global Average Pooling
--        bagian 9-11 (head_top)       : FC, softmax (e^x dengan CORDIC), prediksi
--        HEX1    = digit prediksi
--        HEX3..2 = keyakinan (persen softmax, 2 digit)
--      Mode lihat: KEY[1] menampilkan baris tersimpan berikutnya di LEDR, HEX0 = nomor barisnya.
--      Gambar apa saja bisa diprediksi (tidak harus salah satu dari 30 sampel).
--      sample_match hanya untuk informasi: LEDG[1] menyala bila gambar sama dengan salah satu sampel uji.
--   LEDG[0] = gambar penuh, LEDG[1] = gambar = sampel uji, LEDG[2] = hasil prediksi valid, LEDG[3] = sedang menghitung
--   KEY[2] : input baru (kosongkan gambar)     KEY[0] : reset
-- Tombol DE1 sudah di-debounce di board (Schmitt trigger), jadi cukup sinkronisasi + deteksi tepi.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.head_types_pkg.all;

entity input_board_top is
    port (
        CLOCK_50 : in  std_logic;
        KEY      : in  std_logic_vector(3 downto 0);
        SW       : in  std_logic_vector(9 downto 0);
        HEX0, HEX1, HEX2, HEX3 : out std_logic_vector(6 downto 0);
        LEDR     : out std_logic_vector(9 downto 0);
        LEDG     : out std_logic_vector(7 downto 0)
    );
end entity input_board_top;

architecture rtl of input_board_top is
    signal rst_n               : std_logic;
    signal k1_s0, k1_s1, k1_s2 : std_logic;
    signal k2_s0, k2_s1, k2_s2 : std_logic;
    signal k1_press, k2_press  : std_logic;
    signal load                : std_logic;
    signal image               : std_logic_vector(99 downto 0);
    signal row_cnt             : std_logic_vector(3 downto 0);
    signal full, full_d        : std_logic;
    signal view_r, view_inc    : std_logic_vector(3 downto 0);
    signal row_view            : std_logic_vector(9 downto 0);
    signal found               : std_logic;
    signal idx                 : std_logic_vector(4 downto 0);
    signal gap                 : gap_vec_t;
    signal start, bb_done      : std_logic;
    signal bb_busy, hd_busy    : std_logic;
    signal busy, done          : std_logic;
    signal pass_no             : std_logic_vector(3 downto 0);
    signal pred, pred_r        : std_logic_vector(3 downto 0);
    signal pct, pct_r          : std_logic_vector(6 downto 0);
    signal valid               : std_logic;
    signal d1                  : std_logic_vector(3 downto 0);
    signal tens, ones          : std_logic_vector(3 downto 0);
    signal hex0_d, d2, d3      : std_logic_vector(3 downto 0);
    signal blank_hi            : std_logic;
    signal hex0_s, hex1_s, hex2_s, hex3_s : std_logic_vector(6 downto 0);
    signal probe_v             : std_logic_vector(136 downto 0);
begin
    rst_n <= KEY(0);

    -- sinkronisasi tombol (aktif rendah) + deteksi tepi tekan
    process (CLOCK_50, rst_n)
    begin
        if rst_n = '0' then
            k1_s0 <= '1'; k1_s1 <= '1'; k1_s2 <= '1';
            k2_s0 <= '1'; k2_s1 <= '1'; k2_s2 <= '1';
        elsif rising_edge(CLOCK_50) then
            k1_s0 <= KEY(1); k1_s1 <= k1_s0; k1_s2 <= k1_s1;
            k2_s0 <= KEY(2); k2_s1 <= k2_s0; k2_s2 <= k2_s1;
        end if;
    end process;
    k1_press <= k1_s2 and not k1_s1;
    k2_press <= k2_s2 and not k2_s1;
    load     <= k1_press and not full;

    loader_u : entity work.input_loader_10x10
        port map (clk => CLOCK_50, rst_n => rst_n, clear => k2_press, load => load,
                  row_in => SW, image => image, row_cnt => row_cnt, full => full);

    match_u : entity work.sample_match
        port map (image => image, found => found, idx => idx);

    -- nomor baris yang dilihat (mode lihat), 0..9 lalu kembali ke 0
    view_u : entity work.rca_n
        generic map (N => 4)
        port map (a => view_r, b => "0000", cin => '1', sum => view_inc, cout => open, overflow => open);

    process (CLOCK_50, rst_n)
    begin
        if rst_n = '0' then
            view_r <= (others => '0');
            full_d <= '0';
        elsif rising_edge(CLOCK_50) then
            full_d <= full;
            if full = '1' and full_d = '0' then
                view_r <= (others => '0');               -- baru penuh: mulai dari baris 0
            elsif full = '1' and k1_press = '1' then
                if view_r = "1001" then
                    view_r <= (others => '0');
                else
                    view_r <= view_inc;
                end if;
            end if;
        end if;
    end process;

    -- ambil baris view_r dari gambar: baris r = image(99-10r downto 90-10r)
    process (image, view_r)
        variable r : integer range 0 to 15;
    begin
        r := to_integer(unsigned(view_r));
        row_view <= (others => '0');
        for n in 0 to 9 loop
            if r = n then
                row_view <= image(99 - 10 * n downto 90 - 10 * n);
            end if;
        end loop;
    end process;

    LEDR <= row_view when full = '1' else SW;

    -- bagian 1-11: dijalankan sekali saat gambar baru saja penuh
    busy  <= bb_busy or hd_busy;
    start <= full and not full_d and not busy;

    backbone_u : entity work.resnet_backbone
        port map (clk => CLOCK_50, rst_n => rst_n, start => start, image => image, gap => gap,
                  pass_no => pass_no, busy => bb_busy, done => bb_done);

    process (CLOCK_50, rst_n)
    begin
        if rst_n = '0' then
            pred_r <= (others => '0'); pct_r <= (others => '0'); valid <= '0';
        elsif rising_edge(CLOCK_50) then
            if full = '0' then
                valid <= '0';                       -- gambar dikosongkan / sedang diisi
            end if;
            if start = '1' then
                valid <= '0';
            end if;
            if done = '1' then
                pred_r <= pred;
                pct_r  <= pct;
                valid  <= '1';
            end if;
        end if;
    end process;

    head_u : entity work.head_top
        port map (clk => CLOCK_50, rst_n => rst_n, start => bb_done, gap => gap,
                  pred => pred, pct => pct, logits => open, busy => hd_busy, done => done);

    -- 7-segment: HEX0 = baris, HEX1 = prediksi, HEX3..2 = keyakinan persen
    hex0_d <= view_r when full = '1' else row_cnt;
    bcd_u : entity work.bin2bcd_2d port map (bin => pct_r, tens => tens, ones => ones);
    d1 <= pred_r when valid = '1' else "1111";    -- "1111" ditampilkan '-' oleh seg7_dec
    d2 <= ones   when valid = '1' else "1111";
    d3 <= tens   when valid = '1' else "1111";
    blank_hi <= not full;                         -- kosong selama gambar belum penuh

    h0 : entity work.seg7_dec port map (d => hex0_d, blank => '0',      seg => hex0_s);
    h1 : entity work.seg7_dec port map (d => d1,     blank => blank_hi, seg => hex1_s);
    h2 : entity work.seg7_dec port map (d => d2,     blank => blank_hi, seg => hex2_s);
    h3 : entity work.seg7_dec port map (d => d3,     blank => blank_hi, seg => hex3_s);
    HEX0 <= hex0_s; HEX1 <= hex1_s; HEX2 <= hex2_s; HEX3 <= hex3_s;

    LEDG <= "0000" & busy & valid & found & full;

    -- DEBUG SAJA (tidak memengaruhi fungsi): isi sinyal bisa dibaca dari PC lewat JTAG,
    -- lihat debug_probe.vhd. Boleh dihapus untuk versi final.
    probe_v <= valid & pct_r & pred_r & image & row_cnt & view_r & found & idx & full & SW;
    dbg_u : entity work.debug_probe port map (probe => probe_v);
end architecture rtl;
