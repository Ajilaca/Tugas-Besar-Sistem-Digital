--------------------------------------------------------------------------------
-- bn_unit.vhd                                        (urutan kompilasi: 6)
--
-- Blok "BN" pada diagram: Comp min (+inf), Comp max (-inf), dan BN.
-- Normalisasi min-max per kanal, lalu skala dan geser yang dipelajari:
--
--     y = gamma * (x - min) / (max - min) + beta
--
-- Tiga perintah dari FSM, masing-masing diakhiri pulsa done:
--   mm_start   : pindai satu kanal (SW piksel 10/8/6 bit) -> min dan max
--   div_start  : recip = floor(2^24 / (max - min)) dengan pembagi sekuensial
--                (max = min -> recip = 0, sehingga y = beta)
--   norm_start : tulis ulang kanal di tempat (in place):
--                n = ((x - min) * recip) >> 16        [0..256, Q7.8]
--                y = sat( ((gamma * n) >>> 8) + beta )
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.resnet32_pkg.all;

entity bn_unit is
  port (
    clk        : in  std_logic;
    rst        : in  std_logic;
    mm_start   : in  std_logic;
    div_start  : in  std_logic;
    norm_start : in  std_logic;
    cfg        : in  layer_cfg_t;
    kernel     : in  natural range 0 to 63;      -- kanal yang diproses
    done       : out std_logic := '0';
    rd_ofs     : out ofs_t := (others => '0');
    rd_data    : in  act_t;
    wr_en      : out std_logic;
    wr_ofs     : out ofs_t := (others => '0');
    wr_data    : out act_t := (others => '0');
    p_addr     : out paddr_t := (others => '0');
    p_data     : in  prm_t
  );
end entity bn_unit;

architecture rtl of bn_unit is
  type mode_t is (M_IDLE, M_MM, M_DIV, M_NORM);
  signal mode     : mode_t := M_IDLE;

  signal gen      : std_logic := '0';
  signal idx      : natural range 0 to FM_DEPTH - 1 := 0;
  signal last_idx : natural range 0 to FM_DEPTH - 1 := 0;
  signal base     : natural range 0 to FM_DEPTH - 1 := 0;

  signal v1, v2, v3       : std_logic := '0';
  signal ofs1, ofs2, ofs3 : natural range 0 to FM_DEPTH - 1 := 0;
  signal n3       : signed(NORM_W - 1 downto 0) := (others => '0');
  signal wr_en_i  : std_logic := '0';

  signal mn, mx   : act_t := (others => '0');
  signal recip    : unsigned(RECIP_W - 1 downto 0) := (others => '0');

  signal div_go   : std_logic := '0';
  signal div_rng  : unsigned(ACT_W - 1 downto 0) := (others => '0');
  signal div_q    : unsigned(RECIP_W - 1 downto 0);
  signal div_done : std_logic;
  constant DIVIDEND : unsigned(RECIP_W - 1 downto 0) := shift_left(to_unsigned(1, RECIP_W), RECIP_SHIFT);
begin
  wr_en <= wr_en_i;

  u_div : entity work.seq_divider
    generic map (N => RECIP_W, M => ACT_W)
    port map (clk => clk, rst => rst, start => div_go, dividend => DIVIDEND,
              divisor => div_rng, quotient => div_q, done => div_done);

  process (clk)
    variable rng  : signed(ACT_W downto 0);
    variable d    : unsigned(ACT_W downto 0);
    variable prod : unsigned(ACT_W + RECIP_W downto 0);
    variable t    : signed(ACT_W + NORM_W - 1 downto 0);
    variable y    : signed(ACT_W + NORM_W downto 0);
    variable nn   : natural;
  begin
    if rising_edge(clk) then
      done    <= '0';
      wr_en_i <= '0';
      div_go  <= '0';

      if rst = '1' then
        mode <= M_IDLE;
        gen  <= '0';
        v1 <= '0'; v2 <= '0'; v3 <= '0';

      elsif mm_start = '1' or norm_start = '1' then
        nn       := to_integer(shl(1, 2 * cfg.out_dl, FM_OFS_W + 1));
        base     <= to_integer(shl(kernel, 2 * cfg.out_dl, FM_OFS_W));
        last_idx <= nn - 1;
        idx      <= 0;
        gen      <= '1';
        v1 <= '0'; v2 <= '0'; v3 <= '0';
        if mm_start = '1' then
          mode <= M_MM;
          mn   <= ACT_MAX;     -- Comp min diawali +inf
          mx   <= ACT_MIN;     -- Comp max diawali -inf
        else
          mode   <= M_NORM;
          p_addr <= to_unsigned(cfg.p_base + kernel, P_ADDR_W);
        end if;

      elsif div_start = '1' then
        rng := resize(mx, ACT_W + 1) - resize(mn, ACT_W + 1);
        if rng = 0 then
          recip <= (others => '0');
          done  <= '1';
          mode  <= M_IDLE;
        else
          div_rng <= unsigned(rng(ACT_W - 1 downto 0));
          div_go  <= '1';
          mode    <= M_DIV;
        end if;

      else
        ---------------------------------------- tahap 0: alamat
        if gen = '1' then
          rd_ofs <= to_unsigned(base + idx, FM_OFS_W);
          ofs1   <= base + idx;
          v1     <= '1';
          if idx = last_idx then
            gen <= '0';
          else
            idx <= idx + 1;
          end if;
        else
          v1 <= '0';
        end if;

        ---------------------------------------- tahap 1
        v2   <= v1;
        ofs2 <= ofs1;

        ---------------------------------------- tahap 2
        v3 <= '0';
        if v2 = '1' then
          if mode = M_MM then
            if rd_data < mn then
              mn <= rd_data;
            end if;
            if rd_data > mx then
              mx <= rd_data;
            end if;
          else
            d    := unsigned(resize(rd_data, ACT_W + 1) - resize(mn, ACT_W + 1));
            prod := resize(d * recip, prod'length);
            n3   <= signed(resize(shift_right(prod, NORM_SHIFT), NORM_W));
            ofs3 <= ofs2;
            v3   <= '1';
          end if;
        end if;

        ---------------------------------------- tahap 3: skala, geser, tulis
        if v3 = '1' then
          t := prm_gamma(p_data) * n3;
          y := resize(shift_right(t, ACT_FRAC), y'length) + resize(prm_beta(p_data), y'length);
          wr_en_i <= '1';
          wr_ofs  <= to_unsigned(ofs3, FM_OFS_W);
          wr_data <= sat_act(y);
        end if;

        ---------------------------------------- selesai
        if mode = M_DIV and div_done = '1' then
          recip <= div_q;
          done  <= '1';
          mode  <= M_IDLE;
        end if;
        if (mode = M_MM or mode = M_NORM) and gen = '0' and v1 = '0' and v2 = '0'
           and v3 = '0' and wr_en_i = '0' then
          done <= '1';
          mode <= M_IDLE;
        end if;
      end if;
    end if;
  end process;
end architecture rtl;
