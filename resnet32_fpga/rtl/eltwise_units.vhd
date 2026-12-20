--------------------------------------------------------------------------------
-- eltwise_units.vhd                                  (urutan kompilasi: 7)
--
--   relu_unit  : blok "ReLU" pada diagram. y = max(0, x), di tempat (in place),
--                untuk seluruh tensor ch x D x D (SW piksel 10/8/6 bit).
--   add_unit   : blok "ADD" pada diagram. y = sat(F(x) + shortcut).
--                Shortcut diambil dari input blok. Pada blok pertama Stage 3/4
--                ukuran input blok berbeda, sehingga shortcut di-subsampling
--                (piksel genap) dan kanal yang tidak ada diisi nol (shortcut
--                tanpa parameter, opsi A pada ResNet).
--   gpool_unit : blok "Global pooling" pada diagram. Comp max (diawali -inf)
--                per kanal, 8x8x64 -> 1x1x64 (SW 6 bit).
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.resnet32_pkg.all;

entity relu_unit is
  port (
    clk     : in  std_logic;
    rst     : in  std_logic;
    start   : in  std_logic;
    cfg     : in  layer_cfg_t;     -- memakai out_ch dan out_dl
    done    : out std_logic := '0';
    rd_ofs  : out ofs_t := (others => '0');
    rd_data : in  act_t;
    wr_en   : out std_logic;
    wr_ofs  : out ofs_t := (others => '0');
    wr_data : out act_t
  );
end entity relu_unit;

architecture rtl of relu_unit is
  signal gen      : std_logic := '0';
  signal busy     : std_logic := '0';
  signal idx      : natural range 0 to FM_DEPTH - 1 := 0;
  signal last_idx : natural range 0 to FM_DEPTH - 1 := 0;
  signal v1, v2   : std_logic := '0';
  signal ofs1, ofs2 : natural range 0 to FM_DEPTH - 1 := 0;
  signal wr_en_i  : std_logic := '0';
begin
  wr_en <= wr_en_i;

  process (clk)
  begin
    if rising_edge(clk) then
      done    <= '0';
      wr_en_i <= '0';
      if rst = '1' then
        gen <= '0'; busy <= '0'; v1 <= '0'; v2 <= '0';
      elsif start = '1' then
        last_idx <= to_integer(shl(cfg.out_ch, 2 * cfg.out_dl, FM_OFS_W + 1)) - 1;
        idx  <= 0;
        gen  <= '1';
        busy <= '1';
        v1 <= '0'; v2 <= '0';
      else
        if gen = '1' then
          rd_ofs <= to_unsigned(idx, FM_OFS_W);
          ofs1   <= idx;
          v1     <= '1';
          if idx = last_idx then
            gen <= '0';
          else
            idx <= idx + 1;
          end if;
        else
          v1 <= '0';
        end if;
        v2   <= v1;
        ofs2 <= ofs1;
        if v2 = '1' then
          wr_en_i <= '1';
          wr_ofs  <= to_unsigned(ofs2, FM_OFS_W);
          if rd_data < 0 then
            wr_data <= (others => '0');
          else
            wr_data <= rd_data;
          end if;
        end if;
        if busy = '1' and gen = '0' and v1 = '0' and v2 = '0' and wr_en_i = '0' then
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
use work.resnet32_pkg.all;

entity add_unit is
  port (
    clk      : in  std_logic;
    rst      : in  std_logic;
    start    : in  std_logic;
    cfg      : in  layer_cfg_t;    -- layer K_CONV2: out_ch, out_dl, sc_ch, sc_dl, sc_down
    done     : out std_logic := '0';
    rda_ofs  : out ofs_t := (others => '0');          -- F(x)  (hasil Conv-BN kedua)
    rda_data : in  act_t;
    rdb_ofs  : out ofs_t := (others => '0');          -- shortcut (input blok)
    rdb_data : in  act_t;
    wr_en    : out std_logic;
    wr_ofs   : out ofs_t := (others => '0');
    wr_data  : out act_t
  );
end entity add_unit;

architecture rtl of add_unit is
  signal gen     : std_logic := '0';
  signal busy    : std_logic := '0';
  signal och     : natural range 0 to 64 := 0;
  signal odl     : natural range 0 to 5  := 0;
  signal odim    : natural range 0 to 32 := 0;
  signal sch     : natural range 0 to 64 := 0;
  signal sdl     : natural range 0 to 5  := 0;
  signal down    : boolean := false;
  signal c       : natural range 0 to 63 := 0;
  signal y, x    : natural range 0 to 31 := 0;
  signal idx     : natural range 0 to FM_DEPTH - 1 := 0;
  signal v1, v2  : std_logic := '0';
  signal z1, z2  : std_logic := '0';
  signal ofs1, ofs2 : natural range 0 to FM_DEPTH - 1 := 0;
  signal wr_en_i : std_logic := '0';
begin
  wr_en <= wr_en_i;

  process (clk)
    variable s : signed(ACT_W downto 0);
  begin
    if rising_edge(clk) then
      done    <= '0';
      wr_en_i <= '0';
      if rst = '1' then
        gen <= '0'; busy <= '0'; v1 <= '0'; v2 <= '0';
      elsif start = '1' then
        och  <= cfg.out_ch;
        odl  <= cfg.out_dl;
        odim <= to_integer(shl(1, cfg.out_dl, 6));
        sch  <= cfg.sc_ch;
        sdl  <= cfg.sc_dl;
        down <= cfg.sc_down;
        c <= 0; y <= 0; x <= 0; idx <= 0;
        gen  <= '1';
        busy <= '1';
        v1 <= '0'; v2 <= '0';
      else
        if gen = '1' then
          rda_ofs <= to_unsigned(idx, FM_OFS_W);
          if down then
            rdb_ofs <= shl(c, 2 * sdl, FM_OFS_W) + shl(2 * y, sdl, FM_OFS_W) + to_unsigned(2 * x, FM_OFS_W);
          else
            rdb_ofs <= to_unsigned(idx, FM_OFS_W);
          end if;
          z1   <= to_sl(c >= sch);
          ofs1 <= idx;
          v1   <= '1';
          if x = odim - 1 then
            x <= 0;
            if y = odim - 1 then
              y <= 0;
              if c = och - 1 then
                gen <= '0';
                idx <= 0;
              else
                c   <= c + 1;
                idx <= idx + 1;
              end if;
            else
              y   <= y + 1;
              idx <= idx + 1;
            end if;
          else
            x   <= x + 1;
            idx <= idx + 1;
          end if;
        else
          v1 <= '0';
        end if;
        v2   <= v1;
        z2   <= z1;
        ofs2 <= ofs1;
        if v2 = '1' then
          if z2 = '1' then
            s := resize(rda_data, ACT_W + 1);
          else
            s := resize(rda_data, ACT_W + 1) + resize(rdb_data, ACT_W + 1);
          end if;
          wr_en_i <= '1';
          wr_ofs  <= to_unsigned(ofs2, FM_OFS_W);
          wr_data <= sat_act(s);
        end if;
        if busy = '1' and gen = '0' and v1 = '0' and v2 = '0' and wr_en_i = '0' then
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
use work.resnet32_pkg.all;

entity gpool_unit is
  port (
    clk     : in  std_logic;
    rst     : in  std_logic;
    start   : in  std_logic;
    done    : out std_logic := '0';
    rd_ofs  : out ofs_t := (others => '0');
    rd_data : in  act_t;
    pooled  : out pool_array_t      -- memori 1x1x64
  );
end entity gpool_unit;

architecture rtl of gpool_unit is
  constant PIX     : natural := 2**(2 * POOL_DL);        -- 64 piksel per kanal
  constant N       : natural := POOL_CH * PIX;           -- 4.096
  signal gen       : std_logic := '0';
  signal busy      : std_logic := '0';
  signal idx       : natural range 0 to N - 1 := 0;
  signal v1, v2    : std_logic := '0';
  signal f1, f2, l1, l2 : std_logic := '0';
  signal ch1, ch2  : natural range 0 to POOL_CH - 1 := 0;
  signal cur       : act_t := ACT_MIN;
  signal pool_r    : pool_array_t := (others => (others => '0'));
begin
  pooled <= pool_r;

  process (clk)
    variable m : act_t;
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
          rd_ofs <= to_unsigned(idx, FM_OFS_W);
          v1  <= '1';
          f1  <= to_sl(idx mod PIX = 0);
          l1  <= to_sl(idx mod PIX = PIX - 1);
          ch1 <= idx / PIX;
          if idx = N - 1 then
            gen <= '0';
          else
            idx <= idx + 1;
          end if;
        else
          v1 <= '0';
        end if;
        v2  <= v1;
        f2  <= f1;
        l2  <= l1;
        ch2 <= ch1;
        if v2 = '1' then
          if f2 = '1' then
            m := ACT_MIN;                 -- Comp max diawali -inf
          else
            m := cur;
          end if;
          if rd_data > m then
            m := rd_data;
          end if;
          cur <= m;
          if l2 = '1' then
            pool_r(ch2) <= m;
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
