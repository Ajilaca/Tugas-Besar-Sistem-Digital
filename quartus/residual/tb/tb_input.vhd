-- Testbench input_loader_10x10 + sample_match:
-- tiap sampel dimasukkan baris demi baris (10 pulsa load), lalu dicek image = IMG_ROM, full, dan nomor sampel.
-- Juga dicek: load ke-11 diabaikan, clear mengosongkan, gambar acak tidak cocok.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.head_const_pkg.all;

entity tb_input is
end entity tb_input;

architecture sim of tb_input is
    signal clk     : std_logic := '0';
    signal rst_n   : std_logic := '0';
    signal clear   : std_logic := '0';
    signal load    : std_logic := '0';
    signal row_in  : std_logic_vector(9 downto 0) := (others => '0');
    signal image   : std_logic_vector(99 downto 0);
    signal row_cnt : std_logic_vector(3 downto 0);
    signal full    : std_logic;
    signal found   : std_logic;
    signal idx     : std_logic_vector(4 downto 0);
    signal stop    : boolean := false;
begin
    clk <= not clk after 10 ns when not stop;

    dut : entity work.input_loader_10x10
        port map (clk => clk, rst_n => rst_n, clear => clear, load => load,
                  row_in => row_in, image => image, row_cnt => row_cnt, full => full);
    mt : entity work.sample_match port map (image => image, found => found, idx => idx);

    process
        variable errors : integer := 0;
        procedure pulse(signal s : out std_logic) is
        begin
            s <= '1'; wait until rising_edge(clk); s <= '0'; wait until rising_edge(clk);
        end procedure;
    begin
        wait until rising_edge(clk); rst_n <= '1'; wait until rising_edge(clk);
        for n in 0 to N_SAMPLES - 1 loop
            pulse(clear);
            for r in 0 to 9 loop
                assert full = '0' and to_integer(unsigned(row_cnt)) = r
                    report "row_cnt/full salah sebelum baris " & integer'image(r) severity error;
                row_in <= IMG_ROM(n)(99 - 10 * r downto 90 - 10 * r);
                pulse(load);
            end loop;
            row_in <= (others => '1');
            pulse(load);                                   -- load ke-11 harus diabaikan
            wait for 1 ns;
            if image /= IMG_ROM(n) or full /= '1' or found /= '1'
               or to_integer(unsigned(idx)) /= n or row_cnt /= "1010" then
                report "SALAH sampel " & integer'image(n) severity error;
                errors := errors + 1;
            else
                report "sampel " & integer'image(n) & " OK -> cocok sampel " & integer'image(to_integer(unsigned(idx)));
            end if;
        end loop;
        -- gambar yang bukan sampel
        pulse(clear);
        for r in 0 to 9 loop
            row_in <= "1010101010"; pulse(load);
        end loop;
        wait for 1 ns;
        if found /= '0' or full /= '1' then
            report "SALAH: gambar acak dianggap cocok" severity error; errors := errors + 1;
        end if;
        pulse(clear);
        wait for 1 ns;
        if image /= (99 downto 0 => '0') or full /= '0' or row_cnt /= "0000" then
            report "SALAH: clear" severity error; errors := errors + 1;
        end if;
        if errors = 0 then
            report "TB_INPUT PASS: 30/30 sampel, load ke-11 diabaikan, gambar acak tidak cocok, clear OK";
        else
            report "TB_INPUT FAIL: " & integer'image(errors) & " kesalahan" severity failure;
        end if;
        stop <= true;
        wait;
    end process;
end architecture sim;
