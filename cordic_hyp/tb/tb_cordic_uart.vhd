library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

entity tb_cordic_uart is end entity;

architecture sim of tb_cordic_uart is
  constant CLK_HZ : positive := 1_600_000;
  constant BAUD   : positive := 100_000;      -- 16 clk/bit
  constant BIT_T  : time := 16 * 625 ns;
  signal clk : std_logic := '0';
  signal rst_n, rx, tx : std_logic := '1';
  signal led : std_logic_vector(1 downto 0);
  signal done : boolean := false;

  procedure send(signal l : out std_logic; b : std_logic_vector(7 downto 0)) is
  begin
    l <= '0'; wait for BIT_T;
    for i in 0 to 7 loop l <= b(i); wait for BIT_T; end loop;
    l <= '1'; wait for BIT_T;
  end procedure;

  procedure recv(signal l : in std_logic; b : out std_logic_vector(7 downto 0)) is
  begin
    wait until l = '0';
    wait for BIT_T + BIT_T / 2;
    for i in 0 to 7 loop b(i) := l; wait for BIT_T; end loop;
  end procedure;
begin
  clk <= not clk after 312500 ps when not done else clk;

  dut : entity work.cordic_uart_top
    generic map (CLK_HZ, BAUD) port map (clk, rst_n, rx, tx, led);

  process
    variable r : std_logic_vector(7 downto 0);
    variable w : std_logic_vector(15 downto 0);
    variable zr, ec, es : real;
    variable zi, ci, si : integer;
    variable maxe : real := 0.0;
    type rarr is array (0 to 4) of real;
    constant TZ : rarr := (0.5, -0.9, 0.0, 1.0, 1.5);   -- 1.5 is clamped to 1.1
  begin
    rst_n <= '0'; wait for 5 us; rst_n <= '1'; wait for 5 us;
    for k in TZ'range loop
      zr := TZ(k);
      zi := integer(round(zr * 16384.0));
      w := std_logic_vector(to_signed(zi, 16));
      send(rx, w(15 downto 8));
      send(rx, w(7 downto 0));
      recv(tx, r); ci := to_integer(signed(r)) * 256;
      recv(tx, r); ci := ci + to_integer(unsigned(r));
      recv(tx, r); si := to_integer(signed(r)) * 256;
      recv(tx, r); si := si + to_integer(unsigned(r));
      if zr > 1.1 then zr := 1.1; end if;
      ec := abs(real(ci) / 16384.0 - cosh(zr));
      es := abs(real(si) / 16384.0 - sinh(zr));
      report "z=" & real'image(TZ(k)) & " cosh=" & real'image(real(ci)/16384.0)
             & " sinh=" & real'image(real(si)/16384.0);
      if ec > maxe then maxe := ec; end if;
      if es > maxe then maxe := es; end if;
      assert ec < 2.0e-4 and es < 2.0e-4 report "UART MISMATCH" severity error;
      wait for 3 * BIT_T;
    end loop;
    report "UART DONE, max abs error = " & real'image(maxe);
    done <= true; wait;
  end process;
end architecture;
