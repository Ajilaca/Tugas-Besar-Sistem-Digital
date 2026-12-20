-- ============================================================================
-- TEST VECTOR dari laptop (tanpa board): ModelSim menjalankan input_board_top, sistem
-- yang sama persis dengan yang diprogram ke board DE1.
-- Testbench ini berperan sebagai "tangan": mengatur SW9..SW0, menekan KEY1 per baris,
-- lalu membaca HEX3..HEX0 dan LEDG seperti yang terlihat di board.
--
-- CARA MENGGANTI / MENAMBAH TEST VECTOR: edit tabel VEKTOR di bawah.
--   * Satu vektor = 10 baris teks, tiap baris 10 karakter '0'/'1'.
--     Baris pertama = baris paling atas, karakter pertama = SW9 (piksel paling kiri).
--     Persis urutan yang Anda masukkan lewat switch di board.
--   * harapan = angka yang Anda maksud (0..9), atau -1 bila tidak tahu / tidak dinilai.
--   * Nomor vektor harus urut mulai 0 dan JUMLAH_VEKTOR disesuaikan.
--   * Untuk satu vektor saja tetap pakai bentuk "0 => (harapan => ..., gambar => (...))".
--
-- CARA MENJALANKAN (dari folder tb):
--   vsim -c -do vektor_uji.do                  semua vektor
--   vsim -c -do "do vektor_uji.do 3"           hanya vektor nomor 3
--   (di ModelSim GUI: cd ke folder tb, lalu ketik  do vektor_uji.do)
-- Hasil: tabel di transcript + file hasil_vektor_uji.txt.
-- Cek bit-exact dengan model Python: python3 cek_vektor_uji.py
-- ============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_vektor_uji is
    generic (PILIH : integer := -1);    -- -1 = semua vektor, n = hanya vektor nomor n
end entity tb_vektor_uji;

architecture sim of tb_vektor_uji is
    type gambar_t is array (0 to 9) of string(1 to 10);
    type vektor_t is record
        harapan : integer;
        gambar : gambar_t;
    end record;

    -- >>>>>>>>>>>>>>>>>>>>>>>>>>>> EDIT DI SINI <<<<<<<<<<<<<<<<<<<<<<<<<<<<
    constant JUMLAH_VEKTOR : integer := 11;
    type vektor_arr_t is array (0 to JUMLAH_VEKTOR - 1) of vektor_t;
    constant VEKTOR : vektor_arr_t := (
        -- 0: sampel00_digit0
        0 => (harapan => 0, gambar => (
            "0000000000",
            "0000000000",
            "0000011000",
            "0000111100",
            "0001110110",
            "0001000110",
            "0001001110",
            "0001111100",
            "0001111000",
            "0000000000")),
        -- 1: sampel04_digit1
        1 => (harapan => 1, gambar => (
            "0000000000",
            "0000000000",
            "0000001100",
            "0000011000",
            "0000011000",
            "0000011000",
            "0000010000",
            "0000110000",
            "0000100000",
            "0000000000")),
        -- 2: sampel07_digit2
        2 => (harapan => 2, gambar => (
            "0000000000",
            "0000000000",
            "0000111100",
            "0001100010",
            "0001000100",
            "0000001100",
            "0000011000",
            "0001111010",
            "0011101100",
            "0000000000")),
        -- 3: sampel11_digit3
        3 => (harapan => 3, gambar => (
            "0000000000",
            "0000000000",
            "0001110000",
            "0001011000",
            "0000110000",
            "0001111000",
            "0000001100",
            "0000000100",
            "0000111100",
            "0000000000")),
        -- 4: sampel12_digit4
        4 => (harapan => 4, gambar => (
            "0000000000",
            "0000000000",
            "0000100100",
            "0000100100",
            "0001000100",
            "0001000100",
            "0001111100",
            "0000001100",
            "0000001000",
            "0000000000")),
        -- 5: sampel16_digit5
        5 => (harapan => 5, gambar => (
            "0000000000",
            "0000000000",
            "0001111000",
            "0001100000",
            "0001111000",
            "0000000100",
            "0000000010",
            "0000000010",
            "0001111100",
            "0000000000")),
        -- 6: sampel18_digit6
        6 => (harapan => 6, gambar => (
            "0000000000",
            "0000000000",
            "0000100000",
            "0001000000",
            "0001011110",
            "0001110010",
            "0001100010",
            "0001011100",
            "0000111000",
            "0000000000")),
        -- 7: sampel22_digit7
        7 => (harapan => 7, gambar => (
            "0000000000",
            "0000000000",
            "0000000000",
            "0011111100",
            "0000001100",
            "0000000100",
            "0000001100",
            "0000011000",
            "0000111000",
            "0000110000")),
        -- 8: sampel25_digit8
        8 => (harapan => 8, gambar => (
            "0000000000",
            "0000000000",
            "0000001110",
            "0001110110",
            "0001011000",
            "0001110000",
            "0000111100",
            "0000100100",
            "0000111100",
            "0000000000")),
        -- 9: sampel27_digit9
        9 => (harapan => 9, gambar => (
            "0000000000",
            "0000000000",
            "0000000000",
            "0000110000",
            "0001011000",
            "0001111000",
            "0000111100",
            "0000000100",
            "0000000110",
            "0000000010")),
        -- 10: gambar bebas (angka 7 tulisan sendiri, bukan dari 30 sampel).
        --     Model memprediksi 1: contoh keterbatasan model, bukan kesalahan hardware.
        10 => (harapan => 7, gambar => (
            "0000000000",
            "0111111100",
            "0000001100",
            "0000011000",
            "0000110000",
            "0001100000",
            "0001100000",
            "0011000000",
            "0011000000",
            "0000000000"))
    );
    -- >>>>>>>>>>>>>>>>>>>>>>>>>>>> SAMPAI SINI <<<<<<<<<<<<<<<<<<<<<<<<<<<<

    signal CLOCK_50 : std_logic := '0';
    signal KEY      : std_logic_vector(3 downto 0) := "1110";   -- KEY0 = reset (aktif rendah)
    signal SW       : std_logic_vector(9 downto 0) := (others => '0');
    signal HEX0, HEX1, HEX2, HEX3 : std_logic_vector(6 downto 0);
    signal LEDR     : std_logic_vector(9 downto 0);
    signal LEDG     : std_logic_vector(7 downto 0);
    signal selesai  : boolean := false;

    -- baca kembali angka dari pola 7-segment (aktif rendah, seperti di board)
    function seg_ke_char(s : std_logic_vector(6 downto 0)) return character is
    begin
        case s is
            when "1000000" => return '0';
            when "1111001" => return '1';
            when "0100100" => return '2';
            when "0110000" => return '3';
            when "0011001" => return '4';
            when "0010010" => return '5';
            when "0000010" => return '6';
            when "1111000" => return '7';
            when "0000000" => return '8';
            when "0010000" => return '9';
            when "0111111" => return '-';
            when "1111111" => return ' ';
            when others    => return '?';
        end case;
    end function;

    function ke_int(c : character) return integer is
    begin
        if c >= '0' and c <= '9' then
            return character'pos(c) - character'pos('0');
        end if;
        return -1;
    end function;

    function pad(i : integer; n : integer) return string is
        variable s : string(1 to n) := (others => ' ');
        constant t : string := integer'image(i);
    begin
        s(n - t'length + 1 to n) := t;
        return s;
    end function;
begin
    CLOCK_50 <= not CLOCK_50 after 10 ns when not selesai;   -- 50 MHz

    dut : entity work.input_board_top
        port map (CLOCK_50 => CLOCK_50, KEY => KEY, SW => SW,
                  HEX0 => HEX0, HEX1 => HEX1, HEX2 => HEX2, HEX3 => HEX3,
                  LEDR => LEDR, LEDG => LEDG);

    process
        file fo        : text open write_mode is "hasil_vektor_uji.txt";
        variable l     : line;
        variable bits  : string(1 to 100);
        variable c1, c2, c3 : character;
        variable pred, pct  : integer;
        variable n_uji, n_benar, n_label, n_err : integer := 0;
        type ringkas_t is array (0 to JUMLAH_VEKTOR - 1) of integer;
        variable r_pred, r_pct : ringkas_t := (others => -1);
        variable t0    : time;

        procedure tekan(k : integer) is      -- tombol DE1 aktif rendah
        begin
            KEY(k) <= '0';
            for i in 1 to 4 loop wait until rising_edge(CLOCK_50); end loop;
            KEY(k) <= '1';
            for i in 1 to 4 loop wait until rising_edge(CLOCK_50); end loop;
        end procedure;

        procedure cetak(s : string) is
        begin
            write(l, s); writeline(output, l);
        end procedure;
    begin
        -- periksa isi tabel: hanya '0' dan '1'
        for v in 0 to JUMLAH_VEKTOR - 1 loop
            for r in 0 to 9 loop
                for c in 1 to 10 loop
                    assert VEKTOR(v).gambar(r)(c) = '0' or VEKTOR(v).gambar(r)(c) = '1'
                        report "Vektor " & integer'image(v) & " baris " & integer'image(r) &
                               ": karakter harus '0' atau '1'" severity failure;
                end loop;
            end loop;
        end loop;

        for i in 1 to 3 loop wait until rising_edge(CLOCK_50); end loop;
        KEY(0) <= '1';                                   -- lepas reset
        for i in 1 to 3 loop wait until rising_edge(CLOCK_50); end loop;

        for v in 0 to JUMLAH_VEKTOR - 1 loop
            next when PILIH >= 0 and v /= PILIH;
            cetak("");
            cetak("=== Vektor " & integer'image(v) & " (harapan " & integer'image(VEKTOR(v).harapan) & ") ===");

            tekan(2);                                    -- KEY2: input baru
            for r in 0 to 9 loop
                for c in 1 to 10 loop
                    if VEKTOR(v).gambar(r)(c) = '1' then SW(10 - c) <= '1'; else SW(10 - c) <= '0'; end if;
                end loop;
                wait until rising_edge(CLOCK_50);
                -- sama seperti di board: LEDR mengikuti SW dan HEX0 = nomor baris yang akan diisi
                assert seg_ke_char(HEX0) = character'val(character'pos('0') + r)
                    report "HEX0 seharusnya " & integer'image(r) severity error;
                tekan(1);                                -- KEY1: simpan baris
                -- gambar ASCII (# = 1, . = 0)
                write(l, string'("   "));
                for c in 1 to 10 loop
                    if VEKTOR(v).gambar(r)(c) = '1' then write(l, string'(" #")); else write(l, string'(" .")); end if;
                    bits(10 * r + c) := VEKTOR(v).gambar(r)(c);
                end loop;
                writeline(output, l);
            end loop;

            assert LEDG(0) = '1' report "LEDG0 (gambar penuh) tidak menyala" severity error;
            cetak("   10 baris tersimpan. Sedang menghitung ResNet... (di laptop sekitar 1 menit, tunggu saja)");
            t0 := now;
            wait until LEDG(2) = '1' for 50 ms;          -- LEDG2 = hasil prediksi valid
            if LEDG(2) /= '1' then
                cetak("   GAGAL: hasil tidak muncul dalam 50 ms");
                n_err := n_err + 1;
            else
                wait until rising_edge(CLOCK_50);
                c1 := seg_ke_char(HEX1); c2 := seg_ke_char(HEX2); c3 := seg_ke_char(HEX3);
                pred := ke_int(c1);
                pct  := 10 * ke_int(c3) + ke_int(c2);
                r_pred(v) := pred; r_pct(v) := pct;
                cetak("   Tampilan board:  HEX3 HEX2 = " & c3 & c2 & "%   HEX1 = " & c1 &
                      "   HEX0 = " & seg_ke_char(HEX0) & "   (waktu hitung " &
                      integer'image((now - t0) / 1 us) & " us)");
                write(l, string'("   Prediksi = ") & integer'image(pred) & ", keyakinan = " &
                         integer'image(pct) & "%");
                if VEKTOR(v).harapan >= 0 then
                    n_label := n_label + 1;
                    if pred = VEKTOR(v).harapan then
                        write(l, string'("  -> BENAR")); n_benar := n_benar + 1;
                    else
                        write(l, string'("  -> SALAH (harusnya ") & integer'image(VEKTOR(v).harapan) & ")");
                    end if;
                end if;
                writeline(output, l);
                write(l, integer'image(v) & " " & integer'image(VEKTOR(v).harapan) & " " &
                         integer'image(pred) & " " & integer'image(pct) & " " & bits);
                writeline(fo, l);
            end if;
            n_uji := n_uji + 1;
        end loop;

        cetak("");
        cetak("+--------+-------+----------+-----------+--------+");
        cetak("| vektor | harap | prediksi | keyakinan | status |");
        cetak("+--------+-------+----------+-----------+--------+");
        for v in 0 to JUMLAH_VEKTOR - 1 loop
            next when PILIH >= 0 and v /= PILIH;
            write(l, "| " & pad(v, 6) & " | ");
            if VEKTOR(v).harapan >= 0 then write(l, pad(VEKTOR(v).harapan, 5)); else write(l, string'("    -")); end if;
            write(l, " | " & pad(r_pred(v), 8) & " | " & pad(r_pct(v), 8) & "% | ");
            if r_pred(v) < 0 then
                write(l, string'("GAGAL "));
            elsif VEKTOR(v).harapan < 0 then
                write(l, string'("  -   "));
            elsif r_pred(v) = VEKTOR(v).harapan then
                write(l, string'("BENAR "));
            else
                write(l, string'("SALAH "));
            end if;
            write(l, string'(" |"));
            writeline(output, l);
        end loop;
        cetak("+--------+-------+----------+-----------+--------+");
        cetak("Diuji " & integer'image(n_uji) & " vektor, benar " & integer'image(n_benar) &
              " dari " & integer'image(n_label) & " yang punya harapan" &
              ", gagal " & integer'image(n_err));
        cetak("Hasil juga ditulis ke hasil_vektor_uji.txt (cek dengan: python3 cek_vektor_uji.py)");
        selesai <= true;
        wait;
    end process;
end architecture sim;
