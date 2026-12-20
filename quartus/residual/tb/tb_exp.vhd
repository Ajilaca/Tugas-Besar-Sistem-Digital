-- Testbench exp_cordic: semua k = 0..255 dibandingkan dengan exp_ref.txt (model bit-exact Python).
-- Juga mencatat selisih terbesar terhadap nilai ideal round(32768*e^(-k/32)).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_exp is
end entity tb_exp;

architecture sim of tb_exp is
    signal clk   : std_logic := '0';
    signal rst_n : std_logic := '0';
    signal start : std_logic := '0';
    signal k     : std_logic_vector(7 downto 0) := (others => '0');
    signal e_out : std_logic_vector(15 downto 0);
    signal done  : std_logic;
    signal stop  : boolean := false;
begin
    clk <= not clk after 10 ns when not stop;
    dut : entity work.exp_cordic port map (clk => clk, rst_n => rst_n, start => start, k => k,
                                           e_out => e_out, done => done);
    process
        file f        : text open read_mode is "exp_ref.txt";
        variable l    : line;
        variable kk, e_ref, e_ideal, got : integer;
        variable errors, maxdiff, cyc, maxcyc : integer := 0;
        variable ch   : character;
    begin
        wait until rising_edge(clk); rst_n <= '1'; wait until rising_edge(clk);
        readline(f, l);                                    -- baris judul
        while not endfile(f) loop
            readline(f, l);
            read(l, kk); read(l, e_ref); read(l, e_ideal);
            k <= std_logic_vector(to_unsigned(kk, 8));
            start <= '1'; wait until rising_edge(clk); start <= '0';
            cyc := 1;
            while done /= '1' loop
                wait until rising_edge(clk); cyc := cyc + 1;
            end loop;
            got := to_integer(unsigned(e_out));
            if cyc > maxcyc then maxcyc := cyc; end if;
            if got /= e_ref then
                report "SALAH k=" & integer'image(kk) & " dapat " & integer'image(got)
                       & " harapan " & integer'image(e_ref) severity error;
                errors := errors + 1;
            end if;
            if abs (got - e_ideal) > maxdiff then maxdiff := abs (got - e_ideal); end if;
            wait until rising_edge(clk);
        end loop;
        if errors = 0 then
            report "TB_EXP PASS: 256/256 bit-exact dengan model Python, selisih maks vs e^x ideal = "
                   & integer'image(maxdiff) & " (dari 32768), latency maks " & integer'image(maxcyc) & " clock";
        else
            report "TB_EXP FAIL: " & integer'image(errors) & " salah" severity failure;
        end if;
        stop <= true;
        wait;
    end process;
end architecture sim;
