-- Fungsi pendukung CORDIC hiperbolik (urutan geser tiap tahap dan gain), salinan dari src/cordic_hyp_pkg.vhd.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

package cordic_hyp_pkg is
  function shift_of(k : natural) return natural;
  function gain_of(n : natural) return real;
end package;

package body cordic_hyp_pkg is
  function shift_of(k : natural) return natural is
    variable s    : natural := 1;
    variable rep  : boolean := false;
  begin
    for j in 0 to k - 1 loop
      if (s = 4 or s = 13 or s = 40) and not rep then
        rep := true;
      else
        rep := false;
        s   := s + 1;
      end if;
    end loop;
    return s;
  end function;

  function gain_of(n : natural) return real is
    variable g : real := 1.0;
    variable s : natural;
  begin
    for k in 0 to n - 1 loop
      s := shift_of(k);
      g := g * sqrt(1.0 - 2.0 ** (-2 * integer(s)));
    end loop;
    return g;
  end function;
end package body;
