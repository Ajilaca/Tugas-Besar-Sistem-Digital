-- Disalin TANPA PERUBAHAN dari branch main: src/cordic_hyp.vhd (proyek CORDIC hiperbolik).
-- Pipelined hyperbolic CORDIC, rotation mode.
-- Input : angle z (signed, Q3.17 by default), valid range |z| < 1.1182
-- Output: cosh(z), sinh(z) in same format, latency = STAGES clocks.
-- exp(z) = cosh(z) + sinh(z)
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
use work.cordic_hyp_pkg.all;

entity cordic_hyp is
  generic (
    W      : positive := 20;   -- word width
    FRAC   : positive := 17;   -- fractional bits
    STAGES : positive := 16    -- pipeline stages (incl. repeated iterations)
  );
  port (
    clk      : in  std_logic;
    rst      : in  std_logic;
    in_valid : in  std_logic;
    z_in     : in  signed(W-1 downto 0);
    out_valid: out std_logic;
    cosh_out : out signed(W-1 downto 0);
    sinh_out : out signed(W-1 downto 0)
  );
end entity;

architecture rtl of cordic_hyp is
  type sarr is array (0 to STAGES) of signed(W-1 downto 0);
  signal x, y, z : sarr;
  signal v       : std_logic_vector(0 to STAGES);

  function atanh_const(s : natural) return signed is
    variable a : real := 2.0 ** (-integer(s));
  begin
    return to_signed(integer(round(0.5 * log((1.0 + a) / (1.0 - a)) * 2.0 ** FRAC)), W);
  end function;

  constant X0 : signed(W-1 downto 0) :=
    to_signed(integer(round((1.0 / gain_of(STAGES)) * 2.0 ** FRAC)), W);
begin
  -- stage 0 registers inputs, pre-scaled by 1/Kh
  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        v(0) <= '0';
      else
        v(0) <= in_valid;
      end if;
      x(0) <= X0;
      y(0) <= (others => '0');
      z(0) <= z_in;
    end if;
  end process;

  gen : for k in 0 to STAGES - 1 generate
    constant SH : natural := shift_of(k);
    constant AT : signed(W-1 downto 0) := atanh_const(SH);
  begin
    process (clk)
    begin
      if rising_edge(clk) then
        if rst = '1' then
          v(k+1) <= '0';
        else
          v(k+1) <= v(k);
        end if;
        if z(k)(W-1) = '0' then   -- z >= 0 : d = +1
          x(k+1) <= x(k) + shift_right(y(k), SH);
          y(k+1) <= y(k) + shift_right(x(k), SH);
          z(k+1) <= z(k) - AT;
        else                      -- z < 0  : d = -1
          x(k+1) <= x(k) - shift_right(y(k), SH);
          y(k+1) <= y(k) - shift_right(x(k), SH);
          z(k+1) <= z(k) + AT;
        end if;
      end if;
    end process;
  end generate;

  cosh_out  <= x(STAGES);
  sinh_out  <= y(STAGES);
  out_valid <= v(STAGES);
end architecture;
