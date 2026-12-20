-- Testbench bagian 9-11: jalankan 30 sampel dari GAP_ROM, bandingkan logit, prediksi, dan persen
-- dengan referensi bit-exact dari Python (tb/head_ref.txt, dibuat gen_head_vhdl.py).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use work.head_types_pkg.all;
use work.head_const_pkg.all;

entity tb_head is
end entity tb_head;

architecture sim of tb_head is
    signal clk    : std_logic := '0';
    signal rst_n  : std_logic := '0';
    signal start  : std_logic := '0';
    signal gap    : gap_vec_t := (others => (others => '0'));
    signal pred   : std_logic_vector(3 downto 0);
    signal pct    : std_logic_vector(6 downto 0);
    signal logits : logit_vec_t;
    signal busy, done : std_logic;
    signal tens, ones : std_logic_vector(3 downto 0);
    signal finished : boolean := false;
begin
    clk <= not clk after 10 ns when not finished;   -- 50 MHz

    dut : entity work.head_top
        port map (clk => clk, rst_n => rst_n, start => start, gap => gap,
                  pred => pred, pct => pct, logits => logits, busy => busy, done => done);
    bcd : entity work.bin2bcd_2d port map (bin => pct, tens => tens, ones => ones);

    process
        file f       : text open read_mode is "head_ref.txt";
        variable ln  : line;
        variable c   : character;
        variable n, lab, idx, pc, s, lg : integer;
        variable errs, good : integer := 0;
        variable t0, cycles : time;
    begin
        readline(f, ln);   -- header
        wait for 55 ns;
        rst_n <= '1';
        wait until rising_edge(clk);
        for k in 0 to N_SAMPLES - 1 loop
            readline(f, ln);
            read(ln, n); read(ln, lab); read(ln, idx); read(ln, pc); read(ln, s);
            for i in 0 to 15 loop
                gap(i) <= GAP_ROM(k, i);
            end loop;
            start <= '1';
            t0 := now;
            wait until rising_edge(clk);
            start <= '0';
            wait until rising_edge(clk) and done = '1';
            cycles := now - t0;
            wait for 1 ns;
            for j in 0 to 9 loop
                read(ln, lg);
                if to_integer(signed(logits(j))) /= lg then
                    report "sampel " & integer'image(k) & " logit" & integer'image(j) & " = " &
                           integer'image(to_integer(signed(logits(j)))) & ", harusnya " & integer'image(lg)
                        severity error;
                    errs := errs + 1;
                end if;
            end loop;
            if to_integer(unsigned(pred)) /= idx or to_integer(unsigned(pct)) /= pc then
                report "sampel " & integer'image(k) & " pred/pct = " & integer'image(to_integer(unsigned(pred))) &
                       "/" & integer'image(to_integer(unsigned(pct))) & ", harusnya " & integer'image(idx) &
                       "/" & integer'image(pc) severity error;
                errs := errs + 1;
            end if;
            if to_integer(unsigned(tens)) * 10 + to_integer(unsigned(ones)) /= to_integer(unsigned(pct)) then
                report "BCD salah untuk " & integer'image(to_integer(unsigned(pct))) severity error;
                errs := errs + 1;
            end if;
            if idx = lab then good := good + 1; end if;
            report "sampel " & integer'image(k) & ": label " & integer'image(lab) & " prediksi " &
                   integer'image(to_integer(unsigned(pred))) & " persen " & integer'image(to_integer(unsigned(tens))) &
                   integer'image(to_integer(unsigned(ones))) & "  (" & integer'image(cycles / 20 ns) & " clock)";
        end loop;
        if errs = 0 then
            report "LULUS: 30 sampel bit-exact dengan Python (logit, prediksi, persen, BCD). Prediksi benar " &
                   integer'image(good) & "/30";
        else
            report "GAGAL: " & integer'image(errs) & " ketidakcocokan" severity error;
        end if;
        finished <= true;
        wait;
    end process;
end architecture sim;
