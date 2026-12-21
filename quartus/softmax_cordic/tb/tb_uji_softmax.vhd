-- Testbench test vector dinamis: membaca FILE_IN (10 bilangan per baris), menekan KEY1 seperti di board, menulis hasil HEX ke FILE_OUT.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_uji_softmax is
    generic (
        FILE_IN  : string := "hasil/manual/input.txt";
        FILE_OUT : string := "hasil/manual/hasil.txt"
    );
end entity tb_uji_softmax;

architecture sim of tb_uji_softmax is
    signal CLOCK_50 : std_logic := '0';
    signal KEY      : std_logic_vector(3 downto 0) := "1111";
    signal SW       : std_logic_vector(9 downto 0) := (others => '0');
    signal HEX0, HEX1, HEX2, HEX3 : std_logic_vector(6 downto 0);
    signal LEDR     : std_logic_vector(9 downto 0);
    signal LEDG     : std_logic_vector(7 downto 0);
    signal tampil   : integer := 0;
    signal stop     : boolean := false;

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
            when others    => return 0;
        end case;
    end function;
begin
    CLOCK_50 <= not CLOCK_50 after 10 ns when not stop;

    dut : entity work.softmax_cordic_top
        port map (CLOCK_50 => CLOCK_50, KEY => KEY, SW => SW, HEX0 => HEX0, HEX1 => HEX1, HEX2 => HEX2,
                  HEX3 => HEX3, LEDR => LEDR, LEDG => LEDG);

    tampil <= (seg2int(HEX2) * 100 + seg2int(HEX1) * 10 + seg2int(HEX0)) * (-1)
                  when HEX3 = "0111111" else
              seg2int(HEX3) * 1000 + seg2int(HEX2) * 100 + seg2int(HEX1) * 10 + seg2int(HEX0);

    process
        file fi        : text;
        file fo        : text;
        variable li    : line;
        variable lo    : line;
        variable xv    : integer;
        variable no    : integer := 0;
        variable cyc   : integer;
        variable t0, t1 : time;
    begin
        file_open(fi, FILE_IN, read_mode);
        file_open(fo, FILE_OUT, write_mode);
        while not endfile(fi) loop
            readline(fi, li);
            report "=== Sampel " & integer'image(no) severity note;
            KEY(0) <= '0';
            wait for 100 ns;
            KEY(0) <= '1';
            wait until rising_edge(CLOCK_50);
            t0 := now;
            for k in 0 to 9 loop
                read(li, xv);
                SW <= std_logic_vector(to_signed(xv, 10));
                wait for 200 ns;
                KEY(1) <= '0';
                wait for 200 ns;
                KEY(1) <= '1';
                wait for 200 ns;
            end loop;
            t1 := now;
            cyc := 0;
            while LEDG(2) = '0' and cyc < 5000 loop
                wait until rising_edge(CLOCK_50);
                cyc := cyc + 1;
            end loop;
            wait for 1 ns;
            write(lo, no);
            write(lo, string'(" "));
            write(lo, tampil);
            write(lo, string'(" "));
            write(lo, to_integer(unsigned(LEDG(7 downto 4))));
            write(lo, string'(" "));
            write(lo, t0 / 1 ns);
            write(lo, string'(" "));
            write(lo, t1 / 1 ns);
            write(lo, string'(" "));
            write(lo, now / 1 ns);
            write(lo, string'(" "));
            write(lo, cyc);
            writeline(fo, lo);
            report "    HEX = " & integer'image(tampil) & "  (" & integer'image(cyc) & " clock setelah KEY1 terakhir)"
                severity note;
            wait for 600 ns;
            no := no + 1;
        end loop;
        file_close(fo);
        stop <= true;
        wait;
    end process;
end architecture sim;
