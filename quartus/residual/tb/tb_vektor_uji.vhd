-- ============================================================================
-- TEST VECTOR DINAMIS dari laptop (tanpa board): ModelSim menjalankan input_board_top,
-- sistem yang sama persis dengan yang diprogram ke board DE1.
-- Testbench ini berperan sebagai "tangan": menekan KEY2 (gambar baru), mengatur SW9..SW0
-- dan menekan KEY1 untuk tiap baris, lalu membaca HEX3..HEX0 dan LEDG seperti di board.
--
-- Sampel TIDAK ditulis di file ini. Cara biasa (dari folder tb):
--   python3 uji_sampel.py <file sampel>     atau tanpa argumen untuk menempel sampel
-- Skrip itu mengubah sampel menjadi FILE_IN lalu menjalankan vektor_uji.do.
--
-- Format FILE_IN (satu baris per sampel):   <harapan> <100 karakter 0/1>
--   harapan = angka yang dimaksud (0..9) atau -1 bila tidak dinilai.
--   100 karakter = baris 0 (atas) sampai baris 9, tiap baris SW9 (kiri) .. SW0.
-- FILE_OUT (satu baris per sampel):
--   <no> <harapan> <prediksi> <persen> <t_mulai_ns> <t_penuh_ns> <t_hasil_ns> <100 bit>
--
-- Sinyal detail_on = '1' selama 12 us sejak pass 2 dimulai; dipakai vektor_uji.do untuk
-- merekam detail MAC (clock, FSM, pengali, akumulator) hanya pada jendela itu.
-- ============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
library modelsim_lib;
use modelsim_lib.util.all;

entity tb_vektor_uji is
    generic (FILE_IN  : string := "vektor_input.txt";
             FILE_OUT : string := "hasil_vektor_uji.txt";
             MAKS     : integer := 200);       -- jumlah sampel maksimum per file
end entity tb_vektor_uji;

architecture sim of tb_vektor_uji is
    constant T_TEKAN    : time := 20 us;       -- lama tombol ditekan
    constant T_JEDA     : time := 80 us;       -- jeda setelah tombol dilepas
    constant T_DETAIL   : time := 12 us;       -- lama jendela rekam detail MAC
    constant T_TAHAN    : time := 1 ms;        -- hasil ditahan sebelum sampel berikutnya

    signal CLOCK_50 : std_logic := '0';
    signal KEY      : std_logic_vector(3 downto 0) := "1110";   -- KEY0 = reset (aktif rendah)
    signal SW       : std_logic_vector(9 downto 0) := (others => '0');
    signal HEX0, HEX1, HEX2, HEX3 : std_logic_vector(6 downto 0);
    signal LEDR     : std_logic_vector(9 downto 0);
    signal LEDG     : std_logic_vector(7 downto 0);
    signal selesai  : boolean := false;

    -- angka yang terbaca di 7-segment (15 / 127 = kosong atau bukan angka)
    signal tampil_digit  : std_logic_vector(3 downto 0);
    signal tampil_persen : std_logic_vector(6 downto 0);

    signal spy_pass  : std_logic_vector(3 downto 0) := (others => '0');
    signal detail_on : std_logic := '0';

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

    tampil_digit <= std_logic_vector(to_unsigned(ke_int(seg_ke_char(HEX1)), 4))
                    when ke_int(seg_ke_char(HEX1)) >= 0 else "1111";
    tampil_persen <= std_logic_vector(to_unsigned(10 * ke_int(seg_ke_char(HEX3)) + ke_int(seg_ke_char(HEX2)), 7))
                     when ke_int(seg_ke_char(HEX3)) >= 0 and ke_int(seg_ke_char(HEX2)) >= 0 else "1111111";

    -- jendela rekam detail MAC: 12 us pertama dari pass 2 (layer1.conv2 + residual) tiap sampel
    spy_u : process
    begin
        init_signal_spy("/tb_vektor_uji/dut/pass_no", "/tb_vektor_uji/spy_pass");
        wait;
    end process;

    detail_u : process
    begin
        loop
            wait until spy_pass = "0010";
            detail_on <= '1';
            wait for T_DETAIL;
            detail_on <= '0';
            wait until spy_pass /= "0010";
        end loop;
    end process;

    process
        file fi        : text;
        file fo        : text;
        variable st    : file_open_status;
        variable li, l : line;
        variable harap : integer;
        variable ch    : character;
        variable bits  : string(1 to 100);
        variable ok    : boolean;
        variable c1, c2, c3 : character;
        variable pred, pct  : integer;
        variable n_uji, n_benar, n_label, n_err : integer := 0;
        type ringkas_t is array (0 to MAKS - 1) of integer;
        variable r_harap, r_pred, r_pct : ringkas_t := (others => -1);
        variable t_mulai, t_penuh, t_hasil : time;

        procedure tekan(k : integer) is      -- tombol DE1 aktif rendah
        begin
            KEY(k) <= '0';
            wait for T_TEKAN;
            KEY(k) <= '1';
            wait for T_JEDA;
        end procedure;

        procedure cetak(s : string) is
        begin
            write(l, s); writeline(output, l);
        end procedure;
    begin
        file_open(st, fi, FILE_IN, read_mode);
        assert st = open_ok report "Tidak bisa membuka " & FILE_IN severity failure;
        file_open(st, fo, FILE_OUT, write_mode);
        assert st = open_ok report "Tidak bisa menulis " & FILE_OUT severity failure;

        for i in 1 to 3 loop wait until rising_edge(CLOCK_50); end loop;
        KEY(0) <= '1';                                   -- lepas reset
        wait for T_JEDA;

        while not endfile(fi) and n_uji < MAKS loop
            readline(fi, li);
            next when li'length = 0;
            read(li, harap, ok);
            assert ok report "Baris " & integer'image(n_uji + 1) & " FILE_IN: harapan tidak terbaca" severity failure;
            ch := ' ';
            while ch = ' ' loop read(li, ch); end loop;  -- lewati spasi
            bits(1) := ch;
            read(li, bits(2 to 100), ok);
            assert ok report "Sampel " & integer'image(n_uji) & ": harus 100 karakter 0/1" severity failure;
            for i in 1 to 100 loop
                assert bits(i) = '0' or bits(i) = '1'
                    report "Sampel " & integer'image(n_uji) & ": karakter harus '0' atau '1'" severity failure;
            end loop;

            cetak("");
            if harap >= 0 then
                cetak("=== Sampel " & integer'image(n_uji) & " (harapan " & integer'image(harap) & ") ===");
            else
                cetak("=== Sampel " & integer'image(n_uji) & " ===");
            end if;

            t_mulai := now;
            tekan(2);                                    -- KEY2: gambar baru
            for r in 0 to 9 loop
                for c in 1 to 10 loop
                    if bits(10 * r + c) = '1' then SW(10 - c) <= '1'; else SW(10 - c) <= '0'; end if;
                end loop;
                wait until rising_edge(CLOCK_50);
                -- sama seperti di board: HEX0 = nomor baris yang akan diisi
                assert seg_ke_char(HEX0) = character'val(character'pos('0') + r)
                    report "HEX0 seharusnya " & integer'image(r) severity error;
                tekan(1);                                -- KEY1: simpan baris
                write(l, string'("   "));                -- gambar ASCII (# = 1, . = 0)
                for c in 1 to 10 loop
                    if bits(10 * r + c) = '1' then write(l, string'(" #")); else write(l, string'(" .")); end if;
                end loop;
                writeline(output, l);
            end loop;
            SW <= (others => '0');
            t_penuh := now;

            assert LEDG(0) = '1' report "LEDG0 (gambar penuh) tidak menyala" severity error;
            cetak("   10 baris tersimpan. ResNet sedang menghitung (sekitar 8 ms waktu simulasi)...");
            wait until LEDG(2) = '1' for 50 ms;          -- LEDG2 = hasil prediksi valid
            r_harap(n_uji) := harap;
            if LEDG(2) /= '1' then
                cetak("   GAGAL: hasil tidak muncul dalam 50 ms");
                n_err := n_err + 1;
            else
                t_hasil := now;
                wait until rising_edge(CLOCK_50);
                c1 := seg_ke_char(HEX1); c2 := seg_ke_char(HEX2); c3 := seg_ke_char(HEX3);
                pred := ke_int(c1);
                pct  := 10 * ke_int(c3) + ke_int(c2);
                r_pred(n_uji) := pred; r_pct(n_uji) := pct;
                cetak("   Tampilan board:  HEX3 HEX2 = " & c3 & c2 & "%   HEX1 = " & c1 &
                      "   (waktu hitung " & integer'image((t_hasil - t_penuh) / 1 us) & " us)");
                write(l, string'("   Prediksi = ") & integer'image(pred) & ", keyakinan = " &
                         integer'image(pct) & "%");
                if harap >= 0 then
                    n_label := n_label + 1;
                    if pred = harap then
                        write(l, string'("  -> BENAR")); n_benar := n_benar + 1;
                    else
                        write(l, string'("  -> SALAH (harusnya ") & integer'image(harap) & ")");
                    end if;
                end if;
                writeline(output, l);
                write(l, integer'image(n_uji) & " " & integer'image(harap) & " " &
                         integer'image(pred) & " " & integer'image(pct) & " " &
                         integer'image(t_mulai / 1 ns) & " " & integer'image(t_penuh / 1 ns) & " " &
                         integer'image(t_hasil / 1 ns) & " " & bits);
                writeline(fo, l);
                wait for T_TAHAN;                        -- biar hasil terlihat di waveform
            end if;
            n_uji := n_uji + 1;
        end loop;
        file_close(fi);
        file_close(fo);

        cetak("");
        cetak("+--------+-------+----------+-----------+--------+");
        cetak("| sampel | harap | prediksi | keyakinan | status |");
        cetak("+--------+-------+----------+-----------+--------+");
        for v in 0 to n_uji - 1 loop
            write(l, "| " & pad(v, 6) & " | ");
            if r_harap(v) >= 0 then write(l, pad(r_harap(v), 5)); else write(l, string'("    -")); end if;
            write(l, " | " & pad(r_pred(v), 8) & " | " & pad(r_pct(v), 8) & "% | ");
            if r_pred(v) < 0 then
                write(l, string'("GAGAL "));
            elsif r_harap(v) < 0 then
                write(l, string'("  -   "));
            elsif r_pred(v) = r_harap(v) then
                write(l, string'("BENAR "));
            else
                write(l, string'("SALAH "));
            end if;
            write(l, string'(" |"));
            writeline(output, l);
        end loop;
        cetak("+--------+-------+----------+-----------+--------+");
        cetak("Diuji " & integer'image(n_uji) & " sampel, benar " & integer'image(n_benar) &
              " dari " & integer'image(n_label) & " yang punya harapan" &
              ", gagal " & integer'image(n_err));
        selesai <= true;
        wait;
    end process;
end architecture sim;
