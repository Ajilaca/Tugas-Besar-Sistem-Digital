-- Custom 16-bit Floating-Point Package (1 sign, 7 exponent, 8 mantissa)
-- Format: bit 15 = sign, bits 14..8 = exponent (bias = 63), bits 7..0 = mantissa
-- Subnormals are flushed to zero (exp = 0 -> +0.0); exp = 127 -> Inf (mant=0) / NaN (mant/=0).
-- Rounding mode: IEEE-754 Round to Nearest, Ties to Even (RNE) using G/R/S bits.
-- Compatible with VHDL-2002 (GHDL --std=02, ModelSim vcom -2002, Quartus II).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package fp16_pkg is
  constant FP16_W         : positive := 16;
  constant FP16_EXP_BITS  : positive := 7;
  constant FP16_MANT_BITS : positive := 8;
  constant FP16_BIAS      : integer  := 63;

  subtype fp16_t is std_logic_vector(15 downto 0);
  type fp16_array_t is array (natural range <>) of fp16_t;

  constant FP16_ZERO    : fp16_t := x"0000"; -- +0.0
  constant FP16_ONE     : fp16_t := x"3F00"; -- +1.0  (exp=63, mant=0)
  constant FP16_NEG_ONE : fp16_t := x"BF00"; -- -1.0
  constant FP16_POS_INF : fp16_t := x"7F00"; -- +Inf  (exp=127, mant=0)
  constant FP16_NEG_INF : fp16_t := x"FF00"; -- -Inf
  constant FP16_NAN     : fp16_t := x"7FFF"; -- Canonical quiet NaN
  constant FP16_BN_EPS  : fp16_t := x"2E50"; -- 1e-5  (exp=46, mant=0x50 -> 1.001358e-5)

  function fp16_is_zero(a : fp16_t) return boolean;
  function fp16_is_inf(a : fp16_t) return boolean;
  function fp16_is_nan(a : fp16_t) return boolean;
  function fp16_neg(a : fp16_t) return fp16_t;
  function fp16_relu(a : fp16_t) return fp16_t;

  function fp16_add(a, b : fp16_t) return fp16_t;
  function fp16_sub(a, b : fp16_t) return fp16_t;
  function fp16_mul(a, b : fp16_t) return fp16_t;
  function fp16_div(a, b : fp16_t) return fp16_t;
  function fp16_sqrt(a : fp16_t) return fp16_t;
end package;

package body fp16_pkg is

  function fp16_is_zero(a : fp16_t) return boolean is
  begin
    return a(14 downto 8) = "0000000";
  end function;

  function fp16_is_inf(a : fp16_t) return boolean is
  begin
    return (a(14 downto 8) = "1111111") and (a(7 downto 0) = "00000000");
  end function;

  function fp16_is_nan(a : fp16_t) return boolean is
  begin
    return (a(14 downto 8) = "1111111") and (a(7 downto 0) /= "00000000");
  end function;

  function fp16_neg(a : fp16_t) return fp16_t is
  begin
    if fp16_is_nan(a) then
      return FP16_NAN;
    elsif fp16_is_zero(a) then
      return FP16_ZERO;
    else
      return (not a(15)) & a(14 downto 0);
    end if;
  end function;

  function fp16_relu(a : fp16_t) return fp16_t is
  begin
    if fp16_is_nan(a) then
      return FP16_NAN;
    elsif a(15) = '1' or fp16_is_zero(a) then
      return FP16_ZERO;
    else
      return a;
    end if;
  end function;

  -- Helper: RNE rounding + packing from normalized 8-bit mantissa, G, R, S, sign, and biased exponent
  function fp16_round_pack(
    s_res    : std_logic;
    exp_in   : integer;
    mant_pre : unsigned(7 downto 0);
    g_bit    : std_logic;
    r_bit    : std_logic;
    s_bit    : std_logic
  ) return fp16_t is
    variable round_up     : std_logic;
    variable mant_ext     : unsigned(8 downto 0);
    variable exp_final    : integer;
    variable mant_final   : unsigned(7 downto 0);
    variable res          : fp16_t;
  begin
    round_up  := g_bit and (r_bit or s_bit or mant_pre(0));
    exp_final := exp_in;
    if round_up = '1' then
      mant_ext := ('0' & mant_pre) + 1;
    else
      mant_ext := '0' & mant_pre;
    end if;

    if mant_ext(8) = '1' then
      mant_final := (others => '0');
      exp_final  := exp_final + 1;
    else
      mant_final := mant_ext(7 downto 0);
    end if;

    if exp_final <= 0 then
      return FP16_ZERO;
    elsif exp_final >= 127 then
      return s_res & "1111111" & "00000000";
    else
      res := s_res & std_logic_vector(to_unsigned(exp_final, 7)) & std_logic_vector(mant_final);
      return res;
    end if;
  end function;

  function fp16_add(a, b : fp16_t) return fp16_t is
    variable s_hi, s_lo   : std_logic;
    variable e_hi, e_lo   : integer;
    variable m_hi, m_lo   : std_logic_vector(7 downto 0);
    variable sig_hi       : unsigned(11 downto 0);
    variable sig_lo_raw   : unsigned(11 downto 0);
    variable sig_lo       : unsigned(11 downto 0);
    variable diff         : integer;
    variable sticky       : std_logic;
    variable sum13        : unsigned(12 downto 0);
    variable norm12       : unsigned(11 downto 0);
    variable exp_res      : integer;
    variable lz           : integer;
  begin
    -- Special cases
    if fp16_is_nan(a) or fp16_is_nan(b) then
      return FP16_NAN;
    elsif fp16_is_inf(a) and fp16_is_inf(b) then
      if a(15) = b(15) then
        return a;
      else
        return FP16_NAN;
      end if;
    elsif fp16_is_inf(a) then
      return a;
    elsif fp16_is_inf(b) then
      return b;
    elsif fp16_is_zero(a) and fp16_is_zero(b) then
      return FP16_ZERO;
    elsif fp16_is_zero(a) then
      return b;
    elsif fp16_is_zero(b) then
      return a;
    end if;

    -- Order operands so |hi| >= |lo|
    if unsigned(a(14 downto 0)) >= unsigned(b(14 downto 0)) then
      s_hi := a(15);
      e_hi := to_integer(unsigned(a(14 downto 8)));
      m_hi := a(7 downto 0);
      s_lo := b(15);
      e_lo := to_integer(unsigned(b(14 downto 8)));
      m_lo := b(7 downto 0);
    else
      s_hi := b(15);
      e_hi := to_integer(unsigned(b(14 downto 8)));
      m_hi := b(7 downto 0);
      s_lo := a(15);
      e_lo := to_integer(unsigned(a(14 downto 8)));
      m_lo := a(7 downto 0);
    end if;

    sig_hi     := unsigned(std_logic_vector'('1' & m_hi & "000"));
    sig_lo_raw := unsigned(std_logic_vector'('1' & m_lo & "000"));
    diff       := e_hi - e_lo;

    -- Align smaller significand with sticky bit in bit 0
    if diff = 0 then
      sig_lo := sig_lo_raw;
    elsif diff >= 12 then
      sig_lo := to_unsigned(1, 12);
    else
      sig_lo := shift_right(sig_lo_raw, diff);
      sticky := '0';
      for i in 0 to 11 loop
        if i < diff and sig_lo_raw(i) = '1' then
          sticky := '1';
        end if;
      end loop;
      sig_lo(0) := sig_lo(0) or sticky;
    end if;

    exp_res := e_hi;

    if s_hi = s_lo then
      sum13 := ('0' & sig_hi) + ('0' & sig_lo);
      if sum13(12) = '1' then
        norm12    := sum13(12 downto 1);
        norm12(0) := sum13(1) or sum13(0);
        exp_res   := e_hi + 1;
      else
        norm12 := sum13(11 downto 0);
      end if;
    else
      sum13 := ('0' & sig_hi) - ('0' & sig_lo);
      if sum13 = 0 then
        return FP16_ZERO;
      end if;
      lz := 0;
      for i in 11 downto 0 loop
        if sum13(i) = '1' then
          lz := 11 - i;
          exit;
        end if;
      end loop;
      norm12  := shift_left(sum13(11 downto 0), lz);
      exp_res := e_hi - lz;
    end if;

    return fp16_round_pack(
      s_res    => s_hi,
      exp_in   => exp_res,
      mant_pre => norm12(10 downto 3),
      g_bit    => norm12(2),
      r_bit    => norm12(1),
      s_bit    => norm12(0)
    );
  end function;

  function fp16_sub(a, b : fp16_t) return fp16_t is
  begin
    return fp16_add(a, fp16_neg(b));
  end function;

  function fp16_mul(a, b : fp16_t) return fp16_t is
    variable s_res    : std_logic;
    variable ea, eb   : integer;
    variable exp_res  : integer;
    variable sig_a    : unsigned(8 downto 0);
    variable sig_b    : unsigned(8 downto 0);
    variable prod     : unsigned(17 downto 0);
    variable mant_pre : unsigned(7 downto 0);
    variable g_bit    : std_logic;
    variable r_bit    : std_logic;
    variable s_bit    : std_logic;
  begin
    s_res := a(15) xor b(15);

    if fp16_is_nan(a) or fp16_is_nan(b) then
      return FP16_NAN;
    elsif (fp16_is_inf(a) and fp16_is_zero(b)) or (fp16_is_zero(a) and fp16_is_inf(b)) then
      return FP16_NAN;
    elsif fp16_is_inf(a) or fp16_is_inf(b) then
      return s_res & "1111111" & "00000000";
    elsif fp16_is_zero(a) or fp16_is_zero(b) then
      return FP16_ZERO;
    end if;

    ea      := to_integer(unsigned(a(14 downto 8)));
    eb      := to_integer(unsigned(b(14 downto 8)));
    exp_res := ea + eb - FP16_BIAS;

    sig_a := unsigned('1' & a(7 downto 0));
    sig_b := unsigned('1' & b(7 downto 0));
    prod  := sig_a * sig_b;

    if prod(17) = '1' then
      exp_res  := exp_res + 1;
      mant_pre := prod(16 downto 9);
      g_bit    := prod(8);
      r_bit    := prod(7);
      if prod(6 downto 0) /= 0 then
        s_bit := '1';
      else
        s_bit := '0';
      end if;
    else
      mant_pre := prod(15 downto 8);
      g_bit    := prod(7);
      r_bit    := prod(6);
      if prod(5 downto 0) /= 0 then
        s_bit := '1';
      else
        s_bit := '0';
      end if;
    end if;

    return fp16_round_pack(
      s_res    => s_res,
      exp_in   => exp_res,
      mant_pre => mant_pre,
      g_bit    => g_bit,
      r_bit    => r_bit,
      s_bit    => s_bit
    );
  end function;

  function fp16_div(a, b : fp16_t) return fp16_t is
    variable s_res   : std_logic;
    variable ea, eb  : integer;
    variable exp_res : integer;
    variable num     : unsigned(9 downto 0);
    variable den     : unsigned(9 downto 0);
    variable rem_v   : unsigned(9 downto 0);
    variable q       : unsigned(10 downto 0);
    variable s_bit   : std_logic;
  begin
    s_res := a(15) xor b(15);

    if fp16_is_nan(a) or fp16_is_nan(b) then
      return FP16_NAN;
    elsif (fp16_is_inf(a) and fp16_is_inf(b)) or (fp16_is_zero(a) and fp16_is_zero(b)) then
      return FP16_NAN;
    elsif fp16_is_inf(a) or fp16_is_zero(b) then
      return s_res & "1111111" & "00000000";
    elsif fp16_is_zero(a) or fp16_is_inf(b) then
      return FP16_ZERO;
    end if;

    ea      := to_integer(unsigned(a(14 downto 8)));
    eb      := to_integer(unsigned(b(14 downto 8)));
    exp_res := ea - eb + FP16_BIAS;

    num := unsigned(std_logic_vector'("01" & a(7 downto 0)));
    den := unsigned(std_logic_vector'("01" & b(7 downto 0)));

    if num < den then
      num     := shift_left(num, 1);
      exp_res := exp_res - 1;
    end if;

    rem_v := num;
    q     := (others => '0');
    for i in 10 downto 0 loop
      if rem_v >= den then
        rem_v := rem_v - den;
        q(i)  := '1';
      end if;
      if i > 0 then
        rem_v := shift_left(rem_v, 1);
      end if;
    end loop;

    if rem_v /= 0 then
      s_bit := '1';
    else
      s_bit := '0';
    end if;

    return fp16_round_pack(
      s_res    => s_res,
      exp_in   => exp_res,
      mant_pre => q(9 downto 2),
      g_bit    => q(1),
      r_bit    => q(0),
      s_bit    => s_bit
    );
  end function;

  function fp16_sqrt(a : fp16_t) return fp16_t is
    variable ea       : integer;
    variable e_unb    : integer;
    variable exp_res  : integer;
    variable rad      : unsigned(21 downto 0);
    variable rem_v    : unsigned(14 downto 0);
    variable root     : unsigned(10 downto 0);
    variable trial    : unsigned(14 downto 0);
    variable s_bit    : std_logic;
  begin
    if fp16_is_nan(a) then
      return FP16_NAN;
    elsif fp16_is_zero(a) then
      return FP16_ZERO;
    elsif a(15) = '1' then
      return FP16_NAN;
    elsif fp16_is_inf(a) then
      return FP16_POS_INF;
    end if;

    ea    := to_integer(unsigned(a(14 downto 8)));
    e_unb := ea - FP16_BIAS;

    rad := (others => '0');
    if (e_unb mod 2) = 0 then
      exp_res := (e_unb / 2) + FP16_BIAS;
      -- (1 + mant/256) * 2^20 = (256 + mant) * 2^12 -> bits 20..12
      rad(20 downto 12) := unsigned('1' & a(7 downto 0));
    else
      exp_res := ((e_unb - 1) / 2) + FP16_BIAS;
      -- 2 * (1 + mant/256) * 2^20 = (256 + mant) * 2^13 -> bits 21..13
      rad(21 downto 13) := unsigned('1' & a(7 downto 0));
    end if;

    rem_v := (others => '0');
    root  := (others => '0');
    for i in 10 downto 0 loop
      rem_v := shift_left(rem_v, 2) + resize(rad(2*i + 1 downto 2*i), 15);
      trial := shift_left(resize(root, 15), 2) + 1;
      if rem_v >= trial then
        rem_v := rem_v - trial;
        root  := shift_left(root, 1) + 1;
      else
        root  := shift_left(root, 1);
      end if;
    end loop;

    if rem_v /= 0 then
      s_bit := '1';
    else
      s_bit := '0';
    end if;

    return fp16_round_pack(
      s_res    => '0',
      exp_in   => exp_res,
      mant_pre => root(9 downto 2),
      g_bit    => root(1),
      r_bit    => root(0),
      s_bit    => s_bit
    );
  end function;

end package body;
