-- Testbench bagian 1-11: gambar 10x10 -> resnet_backbone (bagian 1-8) -> head_top (bagian 9-11).
-- Membaca tb/backbone_ref.txt (dibuat gen_backbone_vhdl.py): 30 sampel asli + gambar tambahan
-- (sampel diubah 3 piksel, kosong, penuh, papan catur, acak). Untuk tiap gambar dibandingkan
-- 16 nilai GAP, prediksi, dan persen dengan model Python bit-exact.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use work.head_types_pkg.all;
library modelsim_lib;
use modelsim_lib.util.all;

entity tb_resnet is
    generic (N_IMG : integer := 1000;    -- jumlah gambar maksimum yang diuji (berhenti di akhir file)
             I0    : integer := 0;       -- lewati I0 gambar pertama (untuk menjalankan beberapa simulasi paralel)
             DUMP  : boolean := false);  -- tulis semua penulisan RAM ke ram_writes.txt (debug)
end entity tb_resnet;

architecture sim of tb_resnet is
    signal clk    : std_logic := '0';
    signal rst_n  : std_logic := '0';
    signal start  : std_logic := '0';
    signal image  : std_logic_vector(99 downto 0) := (others => '0');
    signal gap    : gap_vec_t;
    signal bb_done, bb_busy : std_logic;
    signal pass_no : std_logic_vector(3 downto 0);
    signal pred   : std_logic_vector(3 downto 0);
    signal pct    : std_logic_vector(6 downto 0);
    signal hd_done, hd_busy : std_logic;
    signal finished : boolean := false;
    signal spy_we   : std_logic;
    signal spy_wa   : std_logic_vector(10 downto 0);
    signal spy_wd   : std_logic_vector(11 downto 0);
    signal spy_pass : std_logic_vector(3 downto 0);
begin
    -- debug: catat setiap penulisan RAM feature map (pass, alamat, nilai)
    gen_dump : if DUMP generate
        process
            file fd : text open write_mode is "ram_writes.txt";
            variable lo : line;
        begin
            init_signal_spy("/tb_resnet/bb/ram_we", "/tb_resnet/spy_we");
            init_signal_spy("/tb_resnet/bb/waddr", "/tb_resnet/spy_wa");
            init_signal_spy("/tb_resnet/bb/v_reg", "/tb_resnet/spy_wd");
            init_signal_spy("/tb_resnet/bb/pass_r", "/tb_resnet/spy_pass");
            loop
                wait until rising_edge(clk);
                if spy_we = '1' then
                    write(lo, to_integer(unsigned(spy_pass))); write(lo, ' ');
                    write(lo, to_integer(unsigned(spy_wa))); write(lo, ' ');
                    write(lo, to_integer(signed(spy_wd)));
                    writeline(fd, lo);
                end if;
            end loop;
        end process;
    end generate;

    clk <= not clk after 10 ns when not finished;   -- 50 MHz

    bb : entity work.resnet_backbone
        port map (clk => clk, rst_n => rst_n, start => start, image => image, gap => gap,
                  pass_no => pass_no, busy => bb_busy, done => bb_done);

    hd : entity work.head_top
        port map (clk => clk, rst_n => rst_n, start => bb_done, gap => gap,
                  pred => pred, pct => pct, logits => open, busy => hd_busy, done => hd_done);

    process
        file f       : text open read_mode is "backbone_ref.txt";
        variable ln  : line;
        variable ch  : character;
        variable name : string(1 to 24);
        variable nlen : integer;
        variable bits : string(1 to 100);
        variable g, ep, eq, k : integer;
        variable errs : integer := 0;
        variable t0   : time;
        variable cyc, cyc_max : integer := 0;
    begin
        readline(f, ln);   -- header
        wait for 55 ns;
        rst_n <= '1';
        wait until rising_edge(clk);
        for i in 1 to I0 loop
            readline(f, ln);
        end loop;
        k := 0;
        while not endfile(f) and k < N_IMG loop
            readline(f, ln);
            -- nama gambar (sampai spasi)
            name := (others => ' ');
            nlen := 0;
            loop
                read(ln, ch);
                exit when ch = ' ';
                nlen := nlen + 1;
                name(nlen) := ch;
            end loop;
            read(ln, bits);
            for i in 1 to 100 loop
                if bits(i) = '1' then image(100 - i) <= '1'; else image(100 - i) <= '0'; end if;
            end loop;
            wait until rising_edge(clk);
            start <= '1';
            t0 := now;
            wait until rising_edge(clk);
            start <= '0';
            wait until rising_edge(clk) and bb_done = '1';
            cyc := (now - t0) / 20 ns;
            if cyc > cyc_max then cyc_max := cyc; end if;
            wait for 1 ns;
            for i in 0 to 15 loop
                read(ln, g);
                if to_integer(signed(gap(i))) /= g then
                    report name(1 to nlen) & ": GAP[" & integer'image(i) & "] = " &
                           integer'image(to_integer(signed(gap(i)))) & ", harusnya " & integer'image(g)
                        severity error;
                    errs := errs + 1;
                end if;
            end loop;
            read(ln, ep); read(ln, eq);
            wait until rising_edge(clk) and hd_done = '1';
            wait for 1 ns;
            if to_integer(unsigned(pred)) /= ep or to_integer(unsigned(pct)) /= eq then
                report name(1 to nlen) & ": prediksi/persen = " & integer'image(to_integer(unsigned(pred))) &
                       "/" & integer'image(to_integer(unsigned(pct))) & ", harusnya " & integer'image(ep) &
                       "/" & integer'image(eq) severity error;
                errs := errs + 1;
            end if;
            report name(1 to nlen) & ": prediksi " & integer'image(to_integer(unsigned(pred))) & " " &
                   integer'image(to_integer(unsigned(pct))) & "%  (bagian 1-8: " & integer'image(cyc) & " clock)";
            k := k + 1;
        end loop;
        if errs = 0 then
            report "LULUS: " & integer'image(k) & " gambar bit-exact (GAP + prediksi + persen), " &
                   "bagian 1-8 maks " & integer'image(cyc_max) & " clock";
        else
            report "GAGAL: " & integer'image(errs) & " kesalahan" severity error;
        end if;
        finished <= true;
        wait;
    end process;
end architecture sim;
