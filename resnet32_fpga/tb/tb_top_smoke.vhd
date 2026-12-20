--------------------------------------------------------------------------------
-- tb_top_smoke.vhd - uji singkat resnet32_top (pin board): reset, sinkronisasi
-- start dan switch, tampilan "-", led_busy, dan selesainya LOAD + Stage 1.
-- Inferensi penuh diperiksa oleh tb_resnet32.vhd.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_top_smoke is
  generic (DATA_DIR : string := "../data/");
end entity tb_top_smoke;

architecture sim of tb_top_smoke is
  constant TCLK : time := 20 ns;
  signal clk      : std_logic := '0';
  signal rst_n    : std_logic := '0';
  signal start    : std_logic := '0';
  signal sw_img   : std_logic_vector(3 downto 0) := "0001";
  signal seg_idx, seg_val : std_logic_vector(6 downto 0);
  signal led_busy, led_done : std_logic;
  signal stop     : boolean := false;
  constant DASH   : std_logic_vector(6 downto 0) := not "1000000";
begin
  clk <= not clk after TCLK / 2 when not stop;

  dut : entity work.resnet32_top
    generic map (WEIGHT_FILE => DATA_DIR & "weights.hex", PARAM_FILE => DATA_DIR & "params.hex")
    port map (clk => clk, rst_n => rst_n, start => start, sw_img => sw_img,
              seg_idx => seg_idx, seg_val => seg_val, led_busy => led_busy, led_done => led_done);

  process
    variable errors : natural := 0;
  begin
    wait for 10 * TCLK;
    rst_n <= '1';
    wait for 10 * TCLK;
    if seg_idx /= DASH or seg_val /= DASH or led_busy /= '0' then
      errors := errors + 1;
      report "setelah reset: display harus '-' dan led_busy = 0" severity error;
    end if;
    start <= '1';
    wait for 10 * TCLK;
    if led_busy /= '1' then
      errors := errors + 1;
      report "led_busy harus 1 setelah start" severity error;
    end if;
    wait for 2 ms;                                   -- LOAD + sebagian Stage 1
    if led_busy /= '1' or seg_idx /= DASH then
      errors := errors + 1;
      report "selama inferensi led_busy = 1 dan display '-'" severity error;
    end if;
    if errors = 0 then
      report "LULUS: uji singkat top level";
    else
      report "GAGAL: uji singkat top level" severity error;
    end if;
    stop <= true;
    wait;
  end process;
end architecture sim;
