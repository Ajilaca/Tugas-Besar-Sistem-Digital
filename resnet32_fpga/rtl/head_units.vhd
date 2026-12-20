--------------------------------------------------------------------------------
-- head_units.vhd                                     (urutan kompilasi: 8)
--
--   fc_unit      : blok "FC Layer" pada diagram. Mux SW 6 bit memilih masukan
--                  1x1x64, mux SW 4 bit memilih w1..w10 dan b1..b10, lalu MUL
--                  dan ADD. Hasil 10 nilai (logit):
--                    z_j = sat( (sum_c w_jc * g_c) >>> 6 + b_j )
--   softmax_unit : blok "Softmax". p_i = e_i / sum(e), e_i = exp(z_i - zmax)
--                  lewat LUT 256 entri (langkah 1/32), pembagian sekuensial.
--                  p dalam Q0.16 (65536 = 1,0).
--   pred_unit    : blok "Final prediction". Comp max (diawali -inf) atas
--                  10 probabilitas -> idx (kelas) dan val (digit keyakinan
--                  0..9, yaitu floor(p * 10), dibatasi 9).
--   seg7_decoder : dekoder 7-segment {g,f,e,d,c,b,a}.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.resnet32_pkg.all;

entity fc_unit is
  port (
    clk    : in  std_logic;
    rst    : in  std_logic;
    start  : in  std_logic;
    done   : out std_logic := '0';
    pooled : in  pool_array_t;
    w_addr : out waddr_t := (others => '0');
    w_data : in  wgt_t;
    p_addr : out paddr_t := (others => '0');
    p_data : in  prm_t;
    logits : out logit_array_t
  );
end entity fc_unit;

architecture rtl of fc_unit is
  constant N      : natural := NUM_CLASSES * POOL_CH;      -- 640 MAC
  signal gen      : std_logic := '0';
  signal busy     : std_logic := '0';
  signal idx      : natural range 0 to N - 1 := 0;
  signal v1, v2   : std_logic := '0';
  signal f1, f2, l1, l2 : std_logic := '0';
  signal c1, c2   : natural range 0 to POOL_CH - 1 := 0;
  signal j1, j2   : natural range 0 to NUM_CLASSES - 1 := 0;
  signal acc      : signed(ACC_W - 1 downto 0) := (others => '0');
  signal logit_r  : logit_array_t := (others => (others => '0'));
begin
  logits <= logit_r;

  process (clk)
    variable prod : signed(ACT_W + WGT_W - 1 downto 0);
    variable sum  : signed(ACC_W - 1 downto 0);
  begin
    if rising_edge(clk) then
      done <= '0';
      if rst = '1' then
        gen <= '0'; busy <= '0'; v1 <= '0'; v2 <= '0';
      elsif start = '1' then
        idx  <= 0;
        gen  <= '1';
        busy <= '1';
        v1 <= '0'; v2 <= '0';
      else
        if gen = '1' then
          w_addr <= to_unsigned(FC_W_BASE + idx, W_ADDR_W);       -- w[j][c]
          p_addr <= to_unsigned(FC_P_BASE + idx / POOL_CH, P_ADDR_W);  -- b[j]
          v1 <= '1';
          c1 <= idx mod POOL_CH;
          j1 <= idx / POOL_CH;
          f1 <= to_sl(idx mod POOL_CH = 0);
          l1 <= to_sl(idx mod POOL_CH = POOL_CH - 1);
          if idx = N - 1 then
            gen <= '0';
          else
            idx <= idx + 1;
          end if;
        else
          v1 <= '0';
        end if;
        v2 <= v1; c2 <= c1; j2 <= j1; f2 <= f1; l2 <= l1;
        if v2 = '1' then
          prod := pooled(c2) * w_data;                       -- MUL
          if f2 = '1' then
            sum := resize(prod, ACC_W);
          else
            sum := acc + resize(prod, ACC_W);                -- ADD
          end if;
          acc <= sum;
          if l2 = '1' then
            logit_r(j2) <= sat_act(shift_right(sum, WGT_FRAC) + resize(prm_bias(p_data), ACC_W));
          end if;
        end if;
        if busy = '1' and gen = '0' and v1 = '0' and v2 = '0' then
          busy <= '0';
          done <= '1';
        end if;
      end if;
    end if;
  end process;
end architecture rtl;

--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
use work.resnet32_pkg.all;

entity softmax_unit is
  port (
    clk    : in  std_logic;
    rst    : in  std_logic;
    start  : in  std_logic;
    done   : out std_logic := '0';
    logits : in  logit_array_t;
    probs  : out prob_array_t
  );
end entity softmax_unit;

architecture rtl of softmax_unit is
  type exp_lut_t is array (0 to 255) of unsigned(EXP_W - 1 downto 0);

  -- e(n) = round(exp(-n/32) * 65535), dihitung saat elaborasi
  function make_exp_lut return exp_lut_t is
    variable r : exp_lut_t;
    variable v : real;
  begin
    for n in 0 to 255 loop
      v    := exp(-real(n) / 32.0) * 65535.0;
      r(n) := to_unsigned(integer(floor(v + 0.5)), EXP_W);
    end loop;
    return r;
  end function make_exp_lut;

  constant EXP_LUT : exp_lut_t := make_exp_lut;

  type e_array_t is array (0 to NUM_CLASSES - 1) of unsigned(EXP_W - 1 downto 0);
  type st_t is (S_IDLE, S_MAX, S_EXP, S_DIV, S_DIVW);
  signal st      : st_t := S_IDLE;
  signal i       : natural range 0 to NUM_CLASSES - 1 := 0;
  signal zmax    : act_t := (others => '0');
  signal e       : e_array_t := (others => (others => '0'));
  signal sum     : unsigned(SUM_W - 1 downto 0) := (others => '0');
  signal prob_r  : prob_array_t := (others => (others => '0'));

  signal div_go   : std_logic := '0';
  signal div_dvd  : unsigned(31 downto 0) := (others => '0');
  signal div_q    : unsigned(31 downto 0);
  signal div_done : std_logic;
begin
  probs <= prob_r;

  u_div : entity work.seq_divider
    generic map (N => 32, M => SUM_W)
    port map (clk => clk, rst => rst, start => div_go, dividend => div_dvd,
              divisor => sum, quotient => div_q, done => div_done);

  process (clk)
    variable d : signed(ACT_W downto 0);
    variable k : natural range 0 to 255;
  begin
    if rising_edge(clk) then
      done   <= '0';
      div_go <= '0';
      if rst = '1' then
        st <= S_IDLE;
      else
        case st is
          when S_IDLE =>
            if start = '1' then
              zmax <= logits(0);
              i    <= 1;
              st   <= S_MAX;
            end if;

          when S_MAX =>                       -- cari zmax
            if logits(i) > zmax then
              zmax <= logits(i);
            end if;
            if i = NUM_CLASSES - 1 then
              i   <= 0;
              sum <= (others => '0');
              st  <= S_EXP;
            else
              i <= i + 1;
            end if;

          when S_EXP =>                       -- e_i = LUT(min(255, (zmax - z_i) >> 3))
            d := resize(zmax, ACT_W + 1) - resize(logits(i), ACT_W + 1);
            if shift_right(d, 3) > 255 then
              k := 255;
            else
              k := to_integer(shift_right(d, 3));
            end if;
            e(i) <= EXP_LUT(k);
            sum  <= sum + EXP_LUT(k);
            if i = NUM_CLASSES - 1 then
              i  <= 0;
              st <= S_DIV;
            else
              i <= i + 1;
            end if;

          when S_DIV =>                       -- p_i = (e_i << 16) / sum
            div_dvd <= shift_left(resize(e(i), 32), 16);
            div_go  <= '1';
            st      <= S_DIVW;

          when S_DIVW =>
            if div_done = '1' then
              if div_q > 2**PROB_W - 1 then
                prob_r(i) <= (others => '1');
              else
                prob_r(i) <= resize(div_q, PROB_W);
              end if;
              if i = NUM_CLASSES - 1 then
                done <= '1';
                st   <= S_IDLE;
              else
                i  <= i + 1;
                st <= S_DIV;
              end if;
            end if;
        end case;
      end if;
    end if;
  end process;
end architecture rtl;

--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.resnet32_pkg.all;

entity pred_unit is
  port (
    clk   : in  std_logic;
    rst   : in  std_logic;
    start : in  std_logic;
    done  : out std_logic := '0';
    probs : in  prob_array_t;
    idx   : out unsigned(3 downto 0) := (others => '0');      -- kelas prediksi 0..9
    val   : out unsigned(3 downto 0) := (others => '0')       -- digit keyakinan 0..9
  );
end entity pred_unit;

architecture rtl of pred_unit is
  signal run   : std_logic := '0';
  signal i     : natural range 0 to NUM_CLASSES - 1 := 0;
  signal best  : prob_t := (others => '0');
  signal bidx  : natural range 0 to NUM_CLASSES - 1 := 0;
  signal fin   : std_logic := '0';
begin
  process (clk)
    variable v : unsigned(PROB_W + 3 downto 0);
  begin
    if rising_edge(clk) then
      done <= '0';
      fin  <= '0';
      if rst = '1' then
        run <= '0';
      elsif start = '1' then
        best <= probs(0);                  -- setara dengan diawali -inf
        bidx <= 0;
        i    <= 1;
        run  <= '1';
      elsif run = '1' then
        if probs(i) > best then            -- Comp max (seri: indeks terkecil)
          best <= probs(i);
          bidx <= i;
        end if;
        if i = NUM_CLASSES - 1 then
          run <= '0';
          fin <= '1';
        else
          i <= i + 1;
        end if;
      elsif fin = '1' then
        v := resize(best * 10, v'length);
        idx <= to_unsigned(bidx, 4);
        if shift_right(v, 16) > 9 then
          val <= to_unsigned(9, 4);
        else
          val <= resize(shift_right(v, 16), 4);
        end if;
        done <= '1';
      end if;
    end if;
  end process;
end architecture rtl;

--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity seg7_decoder is
  generic (
    ACTIVE_LOW : boolean := true
  );
  port (
    digit : in  unsigned(3 downto 0);
    show  : in  std_logic;                        -- '0' -> tampilkan "-"
    seg   : out std_logic_vector(6 downto 0)      -- {g,f,e,d,c,b,a}
  );
end entity seg7_decoder;

architecture rtl of seg7_decoder is
  signal s : std_logic_vector(6 downto 0);
begin
  process (digit, show)
  begin
    if show = '0' then
      s <= "1000000";                             -- hanya segmen g
    else
      case to_integer(digit) is
        when 0      => s <= "0111111";
        when 1      => s <= "0000110";
        when 2      => s <= "1011011";
        when 3      => s <= "1001111";
        when 4      => s <= "1100110";
        when 5      => s <= "1101101";
        when 6      => s <= "1111101";
        when 7      => s <= "0000111";
        when 8      => s <= "1111111";
        when 9      => s <= "1101111";
        when others => s <= "0000000";
      end case;
    end if;
  end process;
  seg <= not s when ACTIVE_LOW else s;
end architecture rtl;
