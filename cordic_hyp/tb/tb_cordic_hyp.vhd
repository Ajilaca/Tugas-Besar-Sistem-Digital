library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

entity tb_cordic_hyp is end entity;

architecture sim of tb_cordic_hyp is
  constant W      : positive := 20;
  constant FRAC   : positive := 17;
  constant STAGES : positive := 16;
  constant N      : positive := 45;
  constant TOL    : real := 1.5e-4;

  signal clk : std_logic := '0';
  signal rst : std_logic := '1';
  signal in_valid, out_valid : std_logic := '0';
  signal z_in : signed(W-1 downto 0) := (others => '0');
  signal ch, sh : signed(W-1 downto 0);
  signal done : boolean := false;

  function angle(i : natural) return real is
  begin
    return -1.1 + 2.2 * real(i) / real(N - 1);
  end function;
begin
  clk <= not clk after 10 ns when not done else clk;

  dut : entity work.cordic_hyp
    generic map (W => W, FRAC => FRAC, STAGES => STAGES)
    port map (clk, rst, in_valid, z_in, out_valid, ch, sh);

  stim : process
  begin
    wait for 55 ns;
    rst <= '0';
    for i in 0 to N - 1 loop
      wait until rising_edge(clk);
      z_in     <= to_signed(integer(round(angle(i) * 2.0 ** FRAC)), W);
      in_valid <= '1';
    end loop;
    wait until rising_edge(clk);
    in_valid <= '0';
    wait;
  end process;

  chk : process
    variable idx    : natural := 0;
    variable ec, es, maxe : real := 0.0;
    variable zr     : real;
  begin
    loop
      wait until rising_edge(clk);
      if out_valid = '1' then
        zr := angle(idx);
        ec := abs(real(to_integer(ch)) / 2.0 ** FRAC - cosh(zr));
        es := abs(real(to_integer(sh)) / 2.0 ** FRAC - sinh(zr));
        if ec > maxe then maxe := ec; end if;
        if es > maxe then maxe := es; end if;
        assert ec < TOL and es < TOL
          report "MISMATCH z=" & real'image(zr) & " cosh_err=" & real'image(ec)
                 & " sinh_err=" & real'image(es) severity error;
        idx := idx + 1;
        if idx = N then
          report "DONE: " & integer'image(N) & " samples, max abs error = " & real'image(maxe);
          done <= true;
          wait;
        end if;
      end if;
    end loop;
  end process;
end architecture;
