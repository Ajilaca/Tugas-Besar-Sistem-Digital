--------------------------------------------------------------------------------
-- resnet32_top.vhd                                   (urutan kompilasi: 11)
--
-- Top level = controller_fsm + resnet32_datapath.
--
--                +-----------+   kontrol   +-------------------+
--   start ------>|           |------------>|                   |--> seg_idx[6:0]
--   rst_n ------>|    FSM    |             |     DATAPATH      |--> seg_val[6:0]
--                |           |<------------|                   |<-- sw_img[3:0]
--                +-----------+   status    +-------------------+
--                   |      |
--               led_busy led_done
--
-- Pemakaian di board:
--   1. Pilih citra dengan sw_img (0..9).
--   2. start = '1'. Kedua 7-segment menampilkan "-" selama inferensi.
--   3. seg_idx = kelas prediksi, seg_val = keyakinan (digit 0..9, x10%).
--   4. start = '0' sebelum memproses citra berikutnya.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.resnet32_pkg.all;

entity resnet32_top is
  generic (
    SEG_ACTIVE_LOW : boolean := true;               -- sesuaikan dengan board
    RST_ACTIVE_LOW : boolean := true;               -- polaritas tombol reset
    WEIGHT_FILE    : string  := "weights.hex";
    PARAM_FILE     : string  := "params.hex"
  );
  port (
    clk      : in  std_logic;
    rst_n    : in  std_logic;
    start    : in  std_logic;
    sw_img   : in  std_logic_vector(3 downto 0);
    seg_idx  : out std_logic_vector(6 downto 0);    -- {g,f,e,d,c,b,a}
    seg_val  : out std_logic_vector(6 downto 0);
    led_busy : out std_logic;
    led_done : out std_logic
  );
end entity resnet32_top;

architecture rtl of resnet32_top is
  signal rst_in     : std_logic;
  signal rst_sync   : std_logic_vector(1 downto 0) := (others => '1');
  signal rst        : std_logic;
  signal start_sync : std_logic_vector(1 downto 0) := (others => '0');
  signal sw_s0, sw_s1 : std_logic_vector(3 downto 0) := (others => '0');

  signal op          : op_t;
  signal rda_buf, rdb_buf, wr_buf : buf_t;
  signal cfg         : layer_cfg_t;
  signal kernel      : natural range 0 to 63;
  signal load_start, conv_start, mm_start, div_start, norm_start, relu_start,
         add_start, gpool_start, fc_start, smax_start, pred_start : std_logic;
  signal load_done, conv_done, bn_done, relu_done, add_done, gpool_done,
         fc_done, smax_done, pred_done : std_logic;
  signal show_req, busy_i, done_i : std_logic;
begin

  -- reset: assert asinkron, release sinkron
  rst_in <= not rst_n when RST_ACTIVE_LOW else rst_n;
  process (clk, rst_in)
  begin
    if rst_in = '1' then
      rst_sync <= (others => '1');
    elsif rising_edge(clk) then
      rst_sync <= rst_sync(0) & '0';
    end if;
  end process;
  rst <= rst_sync(1);

  -- sinkronisasi start dan switch
  process (clk)
  begin
    if rising_edge(clk) then
      start_sync <= start_sync(0) & start;
      sw_s0      <= sw_img;
      sw_s1      <= sw_s0;
    end if;
  end process;

  u_fsm : entity work.controller_fsm
    port map (
      clk => clk, rst => rst, start => start_sync(1),
      load_done => load_done, conv_done => conv_done, bn_done => bn_done,
      relu_done => relu_done, add_done => add_done, gpool_done => gpool_done,
      fc_done => fc_done, smax_done => smax_done, pred_done => pred_done,
      op => op, rda_buf => rda_buf, rdb_buf => rdb_buf, wr_buf => wr_buf,
      cfg => cfg, kernel => kernel,
      load_start => load_start, conv_start => conv_start, mm_start => mm_start,
      div_start => div_start, norm_start => norm_start, relu_start => relu_start,
      add_start => add_start, gpool_start => gpool_start, fc_start => fc_start,
      smax_start => smax_start, pred_start => pred_start,
      show_req => show_req, busy => busy_i, done => done_i, layer_dbg => open);

  u_dp : entity work.resnet32_datapath
    generic map (SEG_ACTIVE_LOW => SEG_ACTIVE_LOW,
                 WEIGHT_FILE => WEIGHT_FILE, PARAM_FILE => PARAM_FILE)
    port map (
      clk => clk, rst => rst, img_sel => sw_s1,
      op => op, rda_buf => rda_buf, rdb_buf => rdb_buf, wr_buf => wr_buf,
      cfg => cfg, kernel => kernel,
      load_start => load_start, conv_start => conv_start, mm_start => mm_start,
      div_start => div_start, norm_start => norm_start, relu_start => relu_start,
      add_start => add_start, gpool_start => gpool_start, fc_start => fc_start,
      smax_start => smax_start, pred_start => pred_start, show_req => show_req,
      load_done => load_done, conv_done => conv_done, bn_done => bn_done,
      relu_done => relu_done, add_done => add_done, gpool_done => gpool_done,
      fc_done => fc_done, smax_done => smax_done, pred_done => pred_done,
      seg_idx => seg_idx, seg_val => seg_val,
      result_idx => open, result_val => open, result_ok => open,
      dbg_pooled => open, dbg_logits => open, dbg_probs => open);

  led_busy <= busy_i;
  led_done <= done_i;

end architecture rtl;
