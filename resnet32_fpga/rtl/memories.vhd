--------------------------------------------------------------------------------
-- memories.vhd                                       (urutan kompilasi: 3)
--
-- Blok memori:
--   sdp_ram    : RAM simple dual-port (1 baca + 1 tulis), baca sinkron 1 siklus
--   fm_bank    : tiga buffer feature map (blok arsir pada diagram), masing-masing
--                16.384 x 16 bit. Peran buffer (input blok X, P, Q) diatur FSM.
--   weight_rom : bobot konv dan FC, 8 bit, diisi dari file hex (satu nilai per baris)
--   param_rom  : {bias, gamma, beta} per kanal, 48 bit, diisi dari file hex
--
-- File hex dibuat oleh python/export_params.py. Untuk Quartus yang tidak
-- mendukung pembacaan file lewat textio, gunakan file .mif dari skrip yang
-- sama dan atribut ram_init_file (lihat README).
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sdp_ram is
  generic (
    DEPTH  : positive;
    ADDR_W : positive;
    DATA_W : positive
  );
  port (
    clk   : in  std_logic;
    we    : in  std_logic;
    waddr : in  unsigned(ADDR_W - 1 downto 0);
    wdata : in  std_logic_vector(DATA_W - 1 downto 0);
    raddr : in  unsigned(ADDR_W - 1 downto 0);
    rdata : out std_logic_vector(DATA_W - 1 downto 0) := (others => '0')
  );
end entity sdp_ram;

architecture rtl of sdp_ram is
  type mem_t is array (0 to DEPTH - 1) of std_logic_vector(DATA_W - 1 downto 0);
  signal mem : mem_t := (others => (others => '0'));
begin
  process (clk)
  begin
    if rising_edge(clk) then
      if we = '1' then
        mem(to_integer(waddr)) <= wdata;
      end if;
      rdata <= mem(to_integer(raddr));
    end if;
  end process;
end architecture rtl;

--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.resnet32_pkg.all;

entity fm_bank is
  port (
    clk      : in  std_logic;
    -- port baca A dan B (latensi 1 siklus)
    rda_buf  : in  buf_t;
    rda_ofs  : in  ofs_t;
    rda_data : out act_t;
    rdb_buf  : in  buf_t;
    rdb_ofs  : in  ofs_t;
    rdb_data : out act_t;
    -- port tulis
    wr_en    : in  std_logic;
    wr_buf   : in  buf_t;
    wr_ofs   : in  ofs_t;
    wr_data  : in  act_t
  );
end entity fm_bank;

architecture rtl of fm_bank is
  type q_array_t is array (0 to 2) of std_logic_vector(ACT_W - 1 downto 0);
  signal q        : q_array_t;
  signal sel_a_q  : buf_t := "00";
  signal sel_b_q  : buf_t := "00";
  signal wdata_v  : std_logic_vector(ACT_W - 1 downto 0);
begin

  wdata_v <= std_logic_vector(wr_data);

  -- Tiga RAM fisik. Port A dan B tidak pernah membaca buffer yang sama secara
  -- bersamaan (dijamin oleh FSM), sehingga satu port baca per RAM cukup.
  g_buf : for i in 0 to 2 generate
    signal raddr : ofs_t;
    signal we    : std_logic;
  begin
    raddr <= rda_ofs when to_integer(unsigned(rda_buf)) = i else rdb_ofs;
    we    <= wr_en   when to_integer(unsigned(wr_buf))  = i else '0';

    u_ram : entity work.sdp_ram
      generic map (DEPTH => FM_DEPTH, ADDR_W => FM_OFS_W, DATA_W => ACT_W)
      port map (clk => clk, we => we, waddr => wr_ofs, wdata => wdata_v,
                raddr => raddr, rdata => q(i));
  end generate g_buf;

  process (clk)
  begin
    if rising_edge(clk) then
      sel_a_q <= rda_buf;
      sel_b_q <= rdb_buf;
    end if;
  end process;

  process (q, sel_a_q, sel_b_q)
  begin
    case sel_a_q is
      when "00"   => rda_data <= signed(q(0));
      when "01"   => rda_data <= signed(q(1));
      when "10"   => rda_data <= signed(q(2));
      when others => rda_data <= (others => '0');
    end case;
    case sel_b_q is
      when "00"   => rdb_data <= signed(q(0));
      when "01"   => rdb_data <= signed(q(1));
      when "10"   => rdb_data <= signed(q(2));
      when others => rdb_data <= (others => '0');
    end case;
  end process;

end architecture rtl;

--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use work.resnet32_pkg.all;

entity weight_rom is
  generic (
    INIT_FILE : string := "weights.hex"
  );
  port (
    clk  : in  std_logic;
    addr : in  waddr_t;
    data : out wgt_t := (others => '0')
  );
end entity weight_rom;

architecture rtl of weight_rom is
  type rom_t is array (0 to W_DEPTH - 1) of std_logic_vector(WGT_W - 1 downto 0);

  impure function load_rom (fname : string) return rom_t is
    file     f : text open read_mode is fname;
    variable l : line;
    variable v : std_logic_vector(WGT_W - 1 downto 0);
    variable r : rom_t := (others => (others => '0'));
  begin
    for i in rom_t'range loop
      exit when endfile(f);
      readline(f, l);
      hread(l, v);
      r(i) := v;
    end loop;
    return r;
  end function load_rom;

  signal rom : rom_t := load_rom(INIT_FILE);
begin
  process (clk)
  begin
    if rising_edge(clk) then
      if to_integer(addr) < W_DEPTH then
        data <= signed(rom(to_integer(addr)));
      else
        data <= (others => '0');
      end if;
    end if;
  end process;
end architecture rtl;

--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use work.resnet32_pkg.all;

entity param_rom is
  generic (
    INIT_FILE : string := "params.hex"
  );
  port (
    clk  : in  std_logic;
    addr : in  paddr_t;
    data : out prm_t := (others => '0')
  );
end entity param_rom;

architecture rtl of param_rom is
  type rom_t is array (0 to P_DEPTH - 1) of prm_t;

  impure function load_rom (fname : string) return rom_t is
    file     f : text open read_mode is fname;
    variable l : line;
    variable v : prm_t;
    variable r : rom_t := (others => (others => '0'));
  begin
    for i in rom_t'range loop
      exit when endfile(f);
      readline(f, l);
      hread(l, v);
      r(i) := v;
    end loop;
    return r;
  end function load_rom;

  signal rom : rom_t := load_rom(INIT_FILE);
begin
  process (clk)
  begin
    if rising_edge(clk) then
      if to_integer(addr) < P_DEPTH then
        data <= rom(to_integer(addr));
      else
        data <= (others => '0');
      end if;
    end if;
  end process;
end architecture rtl;

--------------------------------------------------------------------------------
-- seq_divider: pembagi restoring tak bertanda, satu bit hasil per siklus.
--   quotient = floor(dividend / divisor), selesai N siklus setelah start.
--   Pembagian dengan nol menghasilkan quotient bernilai semua '1'.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity seq_divider is
  generic (
    N : positive;        -- lebar dividend dan quotient
    M : positive         -- lebar divisor
  );
  port (
    clk      : in  std_logic;
    rst      : in  std_logic;
    start    : in  std_logic;
    dividend : in  unsigned(N - 1 downto 0);
    divisor  : in  unsigned(M - 1 downto 0);
    quotient : out unsigned(N - 1 downto 0);
    done     : out std_logic
  );
end entity seq_divider;

architecture rtl of seq_divider is
  signal rem_r : unsigned(M downto 0)     := (others => '0');
  signal dvs_r : unsigned(M downto 0)     := (others => '0');
  signal dvd_r : unsigned(N - 1 downto 0) := (others => '0');
  signal q_r   : unsigned(N - 1 downto 0) := (others => '0');
  signal cnt   : natural range 0 to N     := 0;
  signal busy  : std_logic                := '0';
begin
  quotient <= q_r;

  process (clk)
    variable r : unsigned(M downto 0);
  begin
    if rising_edge(clk) then
      done <= '0';
      if rst = '1' then
        busy <= '0';
      elsif start = '1' then
        dvd_r <= dividend;
        dvs_r <= '0' & divisor;
        rem_r <= (others => '0');
        q_r   <= (others => '0');
        cnt   <= N;
        busy  <= '1';
      elsif busy = '1' then
        r := rem_r(M - 1 downto 0) & dvd_r(N - 1);
        if r >= dvs_r then
          r   := r - dvs_r;
          q_r <= q_r(N - 2 downto 0) & '1';
        else
          q_r <= q_r(N - 2 downto 0) & '0';
        end if;
        rem_r <= r;
        dvd_r <= dvd_r(N - 2 downto 0) & '0';
        if cnt = 1 then
          busy <= '0';
          done <= '1';
        end if;
        cnt <= cnt - 1;
      end if;
    end if;
  end process;
end architecture rtl;
