--------------------------------------------------------------------------------
-- tb_resnet32.vhd - testbench inferensi penuh (FSM + datapath), VHDL-2008
--
-- Menjalankan satu inferensi untuk citra SEL, lalu membandingkan dengan keluaran
-- golden_model.py (file expected_<SEL>.txt):
--   baris 1-2   : idx, val
--   baris 3-12  : 10 logit FC
--   baris 13-22 : 10 probabilitas softmax
--   baris 23-86 : 64 nilai global pooling
-- Nilai internal diambil dari port debug datapath. Pola 7-segment juga diperiksa.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use work.resnet32_pkg.all;

entity tb_resnet32 is
  generic (
    SEL        : natural := 0;
    DATA_DIR   : string  := "../data/";
    MAX_CYCLES : natural := 200_000_000
  );
end entity tb_resnet32;

architecture sim of tb_resnet32 is
  constant TCLK : time := 20 ns;                     -- 50 MHz

  signal clk      : std_logic := '0';
  signal rst      : std_logic := '1';
  signal start    : std_logic := '0';
  signal img_sel  : std_logic_vector(3 downto 0) := (others => '0');
  signal stop     : boolean := false;

  signal op          : op_t;
  signal rda_buf, rdb_buf, wr_buf : buf_t;
  signal cfg         : layer_cfg_t;
  signal kernel      : natural range 0 to 63;
  signal load_start, conv_start, mm_start, div_start, norm_start, relu_start,
         add_start, gpool_start, fc_start, smax_start, pred_start : std_logic;
  signal load_done, conv_done, bn_done, relu_done, add_done, gpool_done,
         fc_done, smax_done, pred_done : std_logic;
  signal show_req, busy, done : std_logic;
  signal layer_dbg   : natural range 0 to NUM_CONV - 1;
  signal seg_idx, seg_val : std_logic_vector(6 downto 0);
  signal pooled      : pool_array_t;
  signal logits      : logit_array_t;
  signal probs       : prob_array_t;

  type seg_lut_t is array (0 to 9) of std_logic_vector(6 downto 0);
  constant SEG_LUT : seg_lut_t := (            -- aktif-rendah {g,f,e,d,c,b,a}
    not "0111111", not "0000110", not "1011011", not "1001111", not "1100110",
    not "1101101", not "1111101", not "0000111", not "1111111", not "1101111");

  function seg_to_int (s : std_logic_vector(6 downto 0)) return integer is
  begin
    for i in 0 to 9 loop
      if s = SEG_LUT(i) then
        return i;
      end if;
    end loop;
    return -1;
  end function;
begin

  clk <= not clk after TCLK / 2 when not stop;

  u_fsm : entity work.controller_fsm
    port map (
      clk => clk, rst => rst, start => start,
      load_done => load_done, conv_done => conv_done, bn_done => bn_done,
      relu_done => relu_done, add_done => add_done, gpool_done => gpool_done,
      fc_done => fc_done, smax_done => smax_done, pred_done => pred_done,
      op => op, rda_buf => rda_buf, rdb_buf => rdb_buf, wr_buf => wr_buf,
      cfg => cfg, kernel => kernel,
      load_start => load_start, conv_start => conv_start, mm_start => mm_start,
      div_start => div_start, norm_start => norm_start, relu_start => relu_start,
      add_start => add_start, gpool_start => gpool_start, fc_start => fc_start,
      smax_start => smax_start, pred_start => pred_start,
      show_req => show_req, busy => busy, done => done, layer_dbg => layer_dbg);

  u_dp : entity work.resnet32_datapath
    generic map (SEG_ACTIVE_LOW => true,
                 WEIGHT_FILE => DATA_DIR & "weights.hex",
                 PARAM_FILE  => DATA_DIR & "params.hex")
    port map (
      clk => clk, rst => rst, img_sel => img_sel,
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
      dbg_pooled => pooled, dbg_logits => logits, dbg_probs => probs);

  p_stim : process
    file     f      : text;
    variable l      : line;
    variable v      : integer;
    variable e_idx  : integer;
    variable e_val  : integer;
    variable errors : natural := 0;
    variable cyc    : natural := 0;
    variable last_l : integer := -1;

    procedure check (name : string; i : natural; got : integer) is
    begin
      readline(f, l);
      read(l, v);
      if got /= v then
        errors := errors + 1;
        report name & "(" & integer'image(i) & ") = " & integer'image(got)
             & ", golden " & integer'image(v) severity error;
      end if;
    end procedure;
  begin
    img_sel <= std_logic_vector(to_unsigned(SEL, 4));
    rst <= '1';
    wait for 10 * TCLK;
    wait until rising_edge(clk);
    rst <= '0';
    wait for 5 * TCLK;
    assert seg_idx = not "1000000" and seg_val = not "1000000"
      report "7-segment seharusnya '-' sebelum ada hasil" severity error;

    start <= '1';
    report "Inferensi dimulai, SW = " & integer'image(SEL);
    loop
      wait until rising_edge(clk);
      cyc := cyc + 1;
      exit when done = '1';
      if busy = '1' and layer_dbg /= last_l then
        last_l := layer_dbg;
        report "  layer " & integer'image(layer_dbg) & " mulai pada siklus " & integer'image(cyc);
      end if;
      assert seg_idx = not "1000000" or busy = '0'
        report "7-segment seharusnya '-' selama inferensi" severity error;
      assert cyc < MAX_CYCLES report "Timeout" severity failure;
    end loop;
    report "Selesai dalam " & integer'image(cyc) & " siklus ("
         & integer'image(cyc / 50_000) & " ms pada 50 MHz)";

    file_open(f, DATA_DIR & "expected_" & integer'image(SEL) & ".txt", read_mode);
    readline(f, l); read(l, e_idx);
    readline(f, l); read(l, e_val);
    for i in 0 to NUM_CLASSES - 1 loop
      check("logit", i, to_integer(logits(i)));
    end loop;
    for i in 0 to NUM_CLASSES - 1 loop
      check("prob", i, to_integer(probs(i)));
    end loop;
    for i in 0 to POOL_CH - 1 loop
      check("pooled", i, to_integer(pooled(i)));
    end loop;
    file_close(f);

    wait until rising_edge(clk);
    if seg_to_int(seg_idx) /= e_idx or seg_to_int(seg_val) /= e_val then
      errors := errors + 1;
      report "7-segment idx/val = " & integer'image(seg_to_int(seg_idx)) & "/"
           & integer'image(seg_to_int(seg_val)) & ", golden " & integer'image(e_idx)
           & "/" & integer'image(e_val) severity error;
    end if;

    start <= '0';                                  -- kembali ke IDLE, digit tetap
    wait for 10 * TCLK;
    if done /= '0' or seg_to_int(seg_idx) /= e_idx then
      errors := errors + 1;
      report "setelah start = 0: done harus turun dan digit tetap tampil" severity error;
    end if;

    if errors = 0 then
      report "LULUS: SW = " & integer'image(SEL) & " -> idx " & integer'image(e_idx)
           & ", val " & integer'image(e_val) & ", 86 nilai internal cocok dengan golden model";
    else
      report "GAGAL: " & integer'image(errors) & " ketidakcocokan" severity error;
    end if;
    stop <= true;
    wait;
  end process;

end architecture sim;
