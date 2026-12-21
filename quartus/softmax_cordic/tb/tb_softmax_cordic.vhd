-- Testbench top-level: membaca vektor.txt, menekan KEY1 10 kali (HEX harus menampilkan nilai yang baru masuk), menunggu done, lalu membandingkan HEX3..0 dengan P harapan.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_softmax_cordic is
end entity tb_softmax_cordic;

architecture sim of tb_softmax_cordic is
    signal clk  : std_logic := '0';
    signal key  : std_logic_vector(3 downto 0) := "1111";
    signal sw   : std_logic_vector(9 downto 0) := (others => '0');
    signal h0, h1, h2, h3 : std_logic_vector(6 downto 0);
    signal ledr : std_logic_vector(9 downto 0);
    signal ledg : std_logic_vector(7 downto 0);
    signal stop : boolean := false;

    function seg2int(s : std_logic_vector(6 downto 0)) return integer is
    begin
        case s is
            when "1000000" => return 0;
            when "1111001" => return 1;
            when "0100100" => return 2;
            when "0110000" => return 3;
            when "0011001" => return 4;
            when "0010010" => return 5;
            when "0000010" => return 6;
            when "1111000" => return 7;
            when "0000000" => return 8;
            when "0010000" => return 9;
            when "0111111" => return -1;
            when "1111111" => return -2;
            when others    => return -9;
        end case;
    end function;
begin
    clk <= not clk after 10 ns when not stop;

    dut : entity work.softmax_cordic_top
        port map (CLOCK_50 => clk, KEY => key, SW => sw, HEX0 => h0, HEX1 => h1, HEX2 => h2, HEX3 => h3,
                  LEDR => ledr, LEDG => ledg);

    process
        file f         : text open read_mode is "vektor.txt";
        variable ln    : line;
        variable xv    : integer;
        variable exp_p : integer;
        variable got   : integer;
        variable nv, nok, cyc : integer := 0;
        variable maxcyc : integer := 0;
        variable nbad   : integer := 0;
        variable av, e3 : integer;
    begin
        key(0) <= '0';
        wait for 100 ns;
        key(0) <= '1';
        wait until rising_edge(clk);

        while not endfile(f) loop
            readline(f, ln);
            key(0) <= '0';
            wait for 60 ns;
            key(0) <= '1';
            wait until rising_edge(clk);
            for k in 0 to 9 loop
                read(ln, xv);
                sw <= std_logic_vector(to_signed(xv, 10));
                wait for 40 ns;
                key(1) <= '0';
                wait for 100 ns;
                key(1) <= '1';
                wait for 500 ns;
                av := abs(xv);
                if xv < 0 then e3 := -1; else e3 := -2; end if;
                if seg2int(h3) /= e3 or seg2int(h2) /= av / 100 or seg2int(h1) /= (av / 10) mod 10
                   or seg2int(h0) /= av mod 10 or ledg(7 downto 4) /= std_logic_vector(to_unsigned(k + 1, 4)) then
                    nbad := nbad + 1;
                    report "tampilan setelah KEY1 ke-" & integer'image(k + 1) & " untuk x = " & integer'image(xv) & " salah"
                        severity error;
                end if;
            end loop;
            read(ln, exp_p);
            cyc := 0;
            while ledg(2) = '0' and cyc < 5000 loop
                wait until rising_edge(clk);
                cyc := cyc + 1;
            end loop;
            if cyc > maxcyc then maxcyc := cyc; end if;
            wait for 1 ns;
            got := seg2int(h3) * 1000 + seg2int(h2) * 100 + seg2int(h1) * 10 + seg2int(h0);
            nv := nv + 1;
            if got = exp_p and ledg(7 downto 4) = "1010" and nbad = 0 then
                nok := nok + 1;
            else
                report "GAGAL vektor " & integer'image(nv) & ": HEX = " & integer'image(got)
                       & ", harapan = " & integer'image(exp_p) severity error;
            end if;
            nbad := 0;
        end loop;
        report "SELESAI: " & integer'image(nok) & "/" & integer'image(nv) & " lulus, latensi maks "
               & integer'image(maxcyc) & " clock" severity note;
        stop <= true;
        wait;
    end process;
end architecture sim;
