--------------------------------------------------------------------------------
-- conv_unit.vhd                                      (urutan kompilasi: 5)
--
-- Blok "Conv" pada diagram (Stage 1-4). Satu pulsa start menghitung SATU kanal
-- keluaran, yaitu konvolusi 3x3 dengan kernel ke-`kernel`. Nilai `kernel`
-- berasal dari FSM dan berperan sebagai SW pemilih kernel pada diagram
-- (k1..k16 = 4 bit, k1..k32 = 5 bit, k1..k64 = 6 bit).
--
--   * Padding nol: posisi di luar peta masukan bernilai 0 (blok "padding").
--   * Penghitung piksel (SW 10/8/6 bit pada diagram) ada di dalam unit ini.
--   * Stride 2 untuk konvolusi pertama Stage 3 dan Stage 4.
--   * Satu MAC per siklus, pipeline 3 tahap:
--       tahap 0: bangkitkan alamat piksel dan bobot
--       tahap 1: data RAM/ROM tersedia
--       tahap 2: akumulasi; setelah 9*Cin MAC hasil ditulis
--   * out = sat( (sum(x*w) >>> 6) + bias )      [Q7.8]
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.resnet32_pkg.all;

entity conv_unit is
  port (
    clk     : in  std_logic;
    rst     : in  std_logic;
    start   : in  std_logic;
    cfg     : in  layer_cfg_t;
    kernel  : in  natural range 0 to 63;
    done    : out std_logic := '0';
    -- feature map (baca dari buffer sumber, tulis ke buffer tujuan)
    rd_ofs  : out ofs_t := (others => '0');
    rd_data : in  act_t;
    wr_en   : out std_logic;
    wr_ofs  : out ofs_t := (others => '0');
    wr_data : out act_t := (others => '0');
    -- weight ROM dan parameter ROM
    w_addr  : out waddr_t := (others => '0');
    w_data  : in  wgt_t;
    p_addr  : out paddr_t := (others => '0');
    p_data  : in  prm_t
  );
end entity conv_unit;

architecture rtl of conv_unit is
  -- konfigurasi terkunci
  signal in_ch  : natural range 0 to 64 := 1;
  signal idl    : natural range 0 to 5  := 5;
  signal odl    : natural range 0 to 5  := 5;
  signal s2     : boolean := false;
  signal idim   : natural range 0 to 32 := 32;
  signal odim   : natural range 0 to 32 := 32;
  signal kbase  : natural range 0 to 2**W_ADDR_W - 1 := 0;
  signal obase  : natural range 0 to FM_DEPTH - 1 := 0;

  -- penghitung tahap 0
  signal gen    : std_logic := '0';
  signal oy, ox : natural range 0 to 31 := 0;
  signal c      : natural range 0 to 63 := 0;
  signal ky, kx : natural range 0 to 2  := 0;
  signal widx   : natural range 0 to 2**W_ADDR_W - 1 := 0;

  -- pipeline
  signal v1, pad1, first1, last1 : std_logic := '0';
  signal v2, pad2, first2, last2 : std_logic := '0';
  signal oofs1, oofs2, oofs3     : natural range 0 to FM_DEPTH - 1 := 0;
  signal acc     : signed(ACC_W - 1 downto 0) := (others => '0');
  signal wb      : std_logic := '0';
  signal wr_en_i : std_logic := '0';
  signal busy    : std_logic := '0';
begin
  wr_en <= wr_en_i;

  process (clk)
    variable iy, ix   : integer;
    variable pad      : boolean;
    variable lastmac  : boolean;
    variable kb       : natural;
    variable prod     : signed(ACT_W + WGT_W - 1 downto 0);
    variable sum      : signed(ACC_W - 1 downto 0);
    variable ofs      : unsigned(FM_OFS_W - 1 downto 0);
  begin
    if rising_edge(clk) then
      done    <= '0';
      wr_en_i <= '0';

      if rst = '1' then
        gen  <= '0';
        busy <= '0';
        v1   <= '0';
        v2   <= '0';
        wb   <= '0';

      elsif start = '1' then
        kb    := cfg.w_base + kernel * cfg.in_ch * 9;
        in_ch <= cfg.in_ch;
        idl   <= cfg.in_dl;
        odl   <= cfg.out_dl;
        s2    <= cfg.stride2;
        idim  <= to_integer(shl(1, cfg.in_dl, 6));
        odim  <= to_integer(shl(1, cfg.out_dl, 6));
        kbase <= kb;
        widx  <= kb;
        obase <= to_integer(shl(kernel, 2 * cfg.out_dl, FM_OFS_W));
        p_addr <= to_unsigned(cfg.p_base + kernel, P_ADDR_W);
        oy <= 0; ox <= 0; c <= 0; ky <= 0; kx <= 0;
        gen  <= '1';
        busy <= '1';
        v1   <= '0';
        v2   <= '0';
        wb   <= '0';

      else
        ------------------------------------------------ tahap 0: alamat
        if gen = '1' then
          if s2 then
            iy := 2 * oy + ky - 1;
            ix := 2 * ox + kx - 1;
          else
            iy := oy + ky - 1;
            ix := ox + kx - 1;
          end if;
          pad := (iy < 0) or (ix < 0) or (iy >= idim) or (ix >= idim);
          if pad then
            rd_ofs <= (others => '0');
          else
            ofs := shl(c, 2 * idl, FM_OFS_W) + shl(iy, idl, FM_OFS_W) + to_unsigned(ix, FM_OFS_W);
            rd_ofs <= ofs;
          end if;
          w_addr <= to_unsigned(widx, W_ADDR_W);

          lastmac := (c = in_ch - 1) and (ky = 2) and (kx = 2);
          v1     <= '1';
          pad1   <= to_sl(pad);
          first1 <= to_sl(c = 0 and ky = 0 and kx = 0);
          last1  <= to_sl(lastmac);
          oofs1  <= obase + to_integer(shl(oy, odl, FM_OFS_W)) + ox;

          if lastmac then
            c <= 0; ky <= 0; kx <= 0;
            widx <= kbase;
            if ox = odim - 1 then
              ox <= 0;
              if oy = odim - 1 then
                gen <= '0';
              else
                oy <= oy + 1;
              end if;
            else
              ox <= ox + 1;
            end if;
          else
            widx <= widx + 1;
            if kx = 2 then
              kx <= 0;
              if ky = 2 then
                ky <= 0;
                c  <= c + 1;
              else
                ky <= ky + 1;
              end if;
            else
              kx <= kx + 1;
            end if;
          end if;
        else
          v1 <= '0';
        end if;

        ------------------------------------------------ tahap 1: data tersedia
        v2     <= v1;
        pad2   <= pad1;
        first2 <= first1;
        last2  <= last1;
        oofs2  <= oofs1;

        ------------------------------------------------ tahap 2: akumulasi
        if v2 = '1' then
          if pad2 = '1' then
            prod := (others => '0');
          else
            prod := rd_data * w_data;
          end if;
          if first2 = '1' then
            sum := resize(prod, ACC_W);
          else
            sum := acc + resize(prod, ACC_W);
          end if;
          acc <= sum;
          wb  <= last2;
          if last2 = '1' then
            oofs3 <= oofs2;
          end if;
        else
          wb <= '0';
        end if;

        ------------------------------------------------ tulis hasil
        if wb = '1' then
          wr_en_i <= '1';
          wr_ofs  <= to_unsigned(oofs3, FM_OFS_W);
          wr_data <= sat_act(shift_right(acc, WGT_FRAC) + resize(prm_bias(p_data), ACC_W));
        end if;

        if busy = '1' and gen = '0' and v1 = '0' and v2 = '0' and wb = '0' and wr_en_i = '0' then
          busy <= '0';
          done <= '1';
        end if;
      end if;
    end if;
  end process;
end architecture rtl;
