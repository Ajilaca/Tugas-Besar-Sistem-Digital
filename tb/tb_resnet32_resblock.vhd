-- End-to-end testbench for ResNet-32 Residual BasicBlock (FP16 1-7-8).
-- Tests three complete ResNet-32 BasicBlock configurations:
--   Case 1: Stage-1 Identity block      (4x4, C=4->4, stride=1, Option A)
--   Case 2: Stage-2/3 Downsample block  (6x6, C=4->8, stride=2, Option A zero-pad)
--   Case 3: Projection Shortcut block   (4x4, C=2->4, stride=2, Option B 1x1 Conv+BN)
--
-- Loads inputs/weights/BN params from tb/vectors/<case>/, runs each hardware DUT,
-- compares outputs bit-for-bit against golden_fp16.hex, and writes sim_out.hex
-- for independent Python verification.
-- Compatible with VHDL-2002 (GHDL --std=02, ModelSim vcom -2002).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use work.fp16_pkg.all;

entity tb_resnet32_resblock is
  generic (
    VEC_DIR : string := "tb/vectors"
  );
end entity;

architecture sim of tb_resnet32_resblock is
  signal clk  : std_logic := '0';
  signal rst  : std_logic := '1';
  signal done_all : boolean := false;

  -- Case 1 signals: 4x4, C=4->4, stride=1, Option A
  signal c1_start, c1_busy, c1_done : std_logic := '0';
  signal c1_in_we, c1_w1_we, c1_bn1_we, c1_w2_we, c1_bn2_we : std_logic := '0';
  signal c1_in_addr, c1_w1_addr, c1_w2_addr, c1_out_addr : unsigned(15 downto 0) := (others => '0');
  signal c1_bn1_addr, c1_bn2_addr : unsigned(7 downto 0) := (others => '0');
  signal c1_bn1_sel, c1_bn2_sel : std_logic_vector(1 downto 0) := "00";
  signal c1_in_data, c1_w1_data, c1_bn1_data, c1_w2_data, c1_bn2_data : fp16_t := FP16_ZERO;
  signal c1_out_data, c1_out_sdata : fp16_t;
  signal c1_out_valid : std_logic;
  signal c1_out_sidx : unsigned(15 downto 0);

  -- Case 2 signals: 6x6, C=4->8, stride=2, Option A
  signal c2_start, c2_busy, c2_done : std_logic := '0';
  signal c2_in_we, c2_w1_we, c2_bn1_we, c2_w2_we, c2_bn2_we : std_logic := '0';
  signal c2_in_addr, c2_w1_addr, c2_w2_addr, c2_out_addr : unsigned(15 downto 0) := (others => '0');
  signal c2_bn1_addr, c2_bn2_addr : unsigned(7 downto 0) := (others => '0');
  signal c2_bn1_sel, c2_bn2_sel : std_logic_vector(1 downto 0) := "00";
  signal c2_in_data, c2_w1_data, c2_bn1_data, c2_w2_data, c2_bn2_data : fp16_t := FP16_ZERO;
  signal c2_out_data, c2_out_sdata : fp16_t;
  signal c2_out_valid : std_logic;
  signal c2_out_sidx : unsigned(15 downto 0);

  -- Case 3 signals: 4x4, C=2->4, stride=2, Option B (1x1 Conv + BN shortcut)
  signal c3_start, c3_busy, c3_done : std_logic := '0';
  signal c3_in_we, c3_w1_we, c3_bn1_we, c3_w2_we, c3_bn2_we, c3_ws_we, c3_bns_we : std_logic := '0';
  signal c3_in_addr, c3_w1_addr, c3_w2_addr, c3_ws_addr, c3_out_addr : unsigned(15 downto 0) := (others => '0');
  signal c3_bn1_addr, c3_bn2_addr, c3_bns_addr : unsigned(7 downto 0) := (others => '0');
  signal c3_bn1_sel, c3_bn2_sel, c3_bns_sel : std_logic_vector(1 downto 0) := "00";
  signal c3_in_data, c3_w1_data, c3_bn1_data, c3_w2_data, c3_bn2_data, c3_ws_data, c3_bns_data : fp16_t := FP16_ZERO;
  signal c3_out_data, c3_out_sdata : fp16_t;
  signal c3_out_valid : std_logic;
  signal c3_out_sidx : unsigned(15 downto 0);

  function hex_char_to_nibble(c : character) return std_logic_vector is
  begin
    case c is
      when '0' => return "0000";
      when '1' => return "0001";
      when '2' => return "0010";
      when '3' => return "0011";
      when '4' => return "0100";
      when '5' => return "0101";
      when '6' => return "0110";
      when '7' => return "0111";
      when '8' => return "1000";
      when '9' => return "1001";
      when 'A' | 'a' => return "1010";
      when 'B' | 'b' => return "1011";
      when 'C' | 'c' => return "1100";
      when 'D' | 'd' => return "1101";
      when 'E' | 'e' => return "1110";
      when 'F' | 'f' => return "1111";
      when others =>
        assert false report "Invalid hex char: " & c severity failure;
        return "0000";
    end case;
  end function;

  function slv16_to_hex(v : std_logic_vector(15 downto 0)) return string is
    constant HEX : string(1 to 16) := "0123456789ABCDEF";
    variable res : string(1 to 4);
    variable nib : integer;
  begin
    for i in 0 to 3 loop
      nib := to_integer(unsigned(v(15 - i*4 downto 12 - i*4)));
      res(i + 1) := HEX(nib + 1);
    end loop;
    return res;
  end function;

  procedure load_hex_mem(
    constant filepath : in  string;
    signal   we       : out std_logic;
    signal   addr     : out unsigned(15 downto 0);
    signal   data     : out fp16_t;
    signal   clk_s    : in  std_logic
  ) is
    file f         : text;
    variable fstat : file_open_status;
    variable ln    : line;
    variable ch    : character;
    variable ok    : boolean;
    variable tmp   : fp16_t;
    variable idx   : natural := 0;
  begin
    file_open(fstat, f, filepath, read_mode);
    assert fstat = open_ok report "Cannot open file: " & filepath severity failure;
    while not endfile(f) loop
      readline(f, ln);
      if ln'length >= 4 then
        for i in 0 to 3 loop
          read(ln, ch, ok);
          assert ok report "Short hex line in " & filepath severity failure;
          tmp(15 - i*4 downto 12 - i*4) := hex_char_to_nibble(ch);
        end loop;
        wait until rising_edge(clk_s);
        we   <= '1';
        addr <= to_unsigned(idx, 16);
        data <= tmp;
        idx  := idx + 1;
      end if;
    end loop;
    wait until rising_edge(clk_s);
    we <= '0';
    file_close(f);
  end procedure;

  procedure load_bn_mem(
    constant filepath : in  string;
    constant c_out    : in  positive;
    signal   we       : out std_logic;
    signal   sel      : out std_logic_vector(1 downto 0);
    signal   addr     : out unsigned(7 downto 0);
    signal   data     : out fp16_t;
    signal   clk_s    : in  std_logic
  ) is
    file f         : text;
    variable fstat : file_open_status;
    variable ln    : line;
    variable ch    : character;
    variable ok    : boolean;
    variable tmp   : fp16_t;
    variable idx   : natural := 0;
    variable s_idx : natural;
    variable c_idx : natural;
  begin
    file_open(fstat, f, filepath, read_mode);
    assert fstat = open_ok report "Cannot open BN file: " & filepath severity failure;
    while not endfile(f) loop
      readline(f, ln);
      if ln'length >= 4 then
        for i in 0 to 3 loop
          read(ln, ch, ok);
          assert ok report "Short hex line in " & filepath severity failure;
          tmp(15 - i*4 downto 12 - i*4) := hex_char_to_nibble(ch);
        end loop;
        s_idx := idx / c_out;
        c_idx := idx mod c_out;
        wait until rising_edge(clk_s);
        we   <= '1';
        sel  <= std_logic_vector(to_unsigned(s_idx, 2));
        addr <= to_unsigned(c_idx, 8);
        data <= tmp;
        idx  := idx + 1;
      end if;
    end loop;
    wait until rising_edge(clk_s);
    we <= '0';
    file_close(f);
  end procedure;

  procedure check_and_dump(
    constant case_name   : in  string;
    constant gold_path   : in  string;
    constant sim_path    : in  string;
    constant out_size    : in  positive;
    signal   out_addr_s  : out unsigned(15 downto 0);
    signal   out_data_s  : in  fp16_t;
    signal   clk_s       : in  std_logic
  ) is
    file fg, fs    : text;
    variable fstat : file_open_status;
    variable ln_g  : line;
    variable ln_s  : line;
    variable ch    : character;
    variable ok    : boolean;
    variable exp_v : fp16_t;
    variable got_v : fp16_t;
    variable errs  : natural := 0;
  begin
    file_open(fstat, fg, gold_path, read_mode);
    assert fstat = open_ok report "Cannot open golden file: " & gold_path severity failure;
    file_open(fstat, fs, sim_path, write_mode);
    assert fstat = open_ok report "Cannot open sim output file: " & sim_path severity failure;

    for idx in 0 to out_size - 1 loop
      readline(fg, ln_g);
      for i in 0 to 3 loop
        read(ln_g, ch, ok);
        assert ok report "Short hex line in golden file: " & gold_path severity failure;
        exp_v(15 - i*4 downto 12 - i*4) := hex_char_to_nibble(ch);
      end loop;

      out_addr_s <= to_unsigned(idx, 16);
      wait until rising_edge(clk_s);
      wait for 1 ns;
      got_v := out_data_s;

      write(ln_s, slv16_to_hex(got_v));
      writeline(fs, ln_s);

      if got_v /= exp_v then
        report case_name & " MISMATCH idx=" & integer'image(idx)
          & " got=" & slv16_to_hex(got_v) & " exp=" & slv16_to_hex(exp_v)
          severity error;
        errs := errs + 1;
      end if;
    end loop;

    file_close(fg);
    file_close(fs);

    assert errs = 0
      report case_name & " FAILED with " & integer'image(errs) & " mismatches!"
      severity failure;

    report case_name & " PASS: " & integer'image(out_size) & "/" & integer'image(out_size)
      & " outputs matched golden_fp16.hex (100% BIT-EXACT).";
  end procedure;

begin
  clk <= not clk after 5 ns when not done_all else clk;

  -- DUT 1: Identity BasicBlock (4x4, C=4->4, stride=1, Option A)
  dut1 : entity work.resnet32_resblock
    generic map (
      H_IN => 4, W_IN => 4, C_IN => 4, C_OUT => 4, STRIDE => 1, USE_PROJ_SHORTCUT => false
    )
    port map (
      clk => clk, rst => rst, start => c1_start, busy => c1_busy, done => c1_done,
      in_we => c1_in_we, in_addr => c1_in_addr, in_data => c1_in_data,
      w1_we => c1_w1_we, w1_addr => c1_w1_addr, w1_data => c1_w1_data,
      bn1_we => c1_bn1_we, bn1_sel => c1_bn1_sel, bn1_addr => c1_bn1_addr, bn1_data => c1_bn1_data,
      w2_we => c1_w2_we, w2_addr => c1_w2_addr, w2_data => c1_w2_data,
      bn2_we => c1_bn2_we, bn2_sel => c1_bn2_sel, bn2_addr => c1_bn2_addr, bn2_data => c1_bn2_data,
      out_addr => c1_out_addr, out_data => c1_out_data,
      out_valid => c1_out_valid, out_stream_idx => c1_out_sidx, out_stream_data => c1_out_sdata
    );

  -- DUT 2: Downsampling BasicBlock Option A (6x6, C=4->8, stride=2, zero-pad)
  dut2 : entity work.resnet32_resblock
    generic map (
      H_IN => 6, W_IN => 6, C_IN => 4, C_OUT => 8, STRIDE => 2, USE_PROJ_SHORTCUT => false
    )
    port map (
      clk => clk, rst => rst, start => c2_start, busy => c2_busy, done => c2_done,
      in_we => c2_in_we, in_addr => c2_in_addr, in_data => c2_in_data,
      w1_we => c2_w1_we, w1_addr => c2_w1_addr, w1_data => c2_w1_data,
      bn1_we => c2_bn1_we, bn1_sel => c2_bn1_sel, bn1_addr => c2_bn1_addr, bn1_data => c2_bn1_data,
      w2_we => c2_w2_we, w2_addr => c2_w2_addr, w2_data => c2_w2_data,
      bn2_we => c2_bn2_we, bn2_sel => c2_bn2_sel, bn2_addr => c2_bn2_addr, bn2_data => c2_bn2_data,
      out_addr => c2_out_addr, out_data => c2_out_data,
      out_valid => c2_out_valid, out_stream_idx => c2_out_sidx, out_stream_data => c2_out_sdata
    );

  -- DUT 3: Downsampling BasicBlock Option B (4x4, C=2->4, stride=2, 1x1 Conv+BN projection)
  dut3 : entity work.resnet32_resblock
    generic map (
      H_IN => 4, W_IN => 4, C_IN => 2, C_OUT => 4, STRIDE => 2, USE_PROJ_SHORTCUT => true
    )
    port map (
      clk => clk, rst => rst, start => c3_start, busy => c3_busy, done => c3_done,
      in_we => c3_in_we, in_addr => c3_in_addr, in_data => c3_in_data,
      w1_we => c3_w1_we, w1_addr => c3_w1_addr, w1_data => c3_w1_data,
      bn1_we => c3_bn1_we, bn1_sel => c3_bn1_sel, bn1_addr => c3_bn1_addr, bn1_data => c3_bn1_data,
      w2_we => c3_w2_we, w2_addr => c3_w2_addr, w2_data => c3_w2_data,
      bn2_we => c3_bn2_we, bn2_sel => c3_bn2_sel, bn2_addr => c3_bn2_addr, bn2_data => c3_bn2_data,
      ws_we => c3_ws_we, ws_addr => c3_ws_addr, ws_data => c3_ws_data,
      bns_we => c3_bns_we, bns_sel => c3_bns_sel, bns_addr => c3_bns_addr, bns_data => c3_bns_data,
      out_addr => c3_out_addr, out_data => c3_out_data,
      out_valid => c3_out_valid, out_stream_idx => c3_out_sidx, out_stream_data => c3_out_sdata
    );

  p_run : process
    variable cyc : natural;
  begin
    rst <= '1';
    for i in 1 to 5 loop
      wait until rising_edge(clk);
    end loop;
    rst <= '0';
    wait until rising_edge(clk);

    -- ========================================================================
    -- Case 1: Identity BasicBlock (4x4, C=4->4, stride=1)
    -- ========================================================================
    load_hex_mem(VEC_DIR & "/case1_identity/in.hex",  c1_in_we, c1_in_addr, c1_in_data, clk);
    load_hex_mem(VEC_DIR & "/case1_identity/w1.hex",  c1_w1_we, c1_w1_addr, c1_w1_data, clk);
    load_bn_mem (VEC_DIR & "/case1_identity/bn1.hex", 4, c1_bn1_we, c1_bn1_sel, c1_bn1_addr, c1_bn1_data, clk);
    load_hex_mem(VEC_DIR & "/case1_identity/w2.hex",  c1_w2_we, c1_w2_addr, c1_w2_data, clk);
    load_bn_mem (VEC_DIR & "/case1_identity/bn2.hex", 4, c1_bn2_we, c1_bn2_sel, c1_bn2_addr, c1_bn2_data, clk);

    wait until rising_edge(clk);
    c1_start <= '1';
    wait until rising_edge(clk);
    c1_start <= '0';

    cyc := 0;
    loop
      wait until rising_edge(clk);
      cyc := cyc + 1;
      exit when c1_done = '1';
    end loop;
    report "case1_identity finished in " & integer'image(cyc) & " clock cycles.";

    check_and_dump(
      "case1_identity",
      VEC_DIR & "/case1_identity/golden_fp16.hex",
      VEC_DIR & "/case1_identity/sim_out.hex",
      64, c1_out_addr, c1_out_data, clk
    );

    -- ========================================================================
    -- Case 2: Downsampling BasicBlock Option A (6x6, C=4->8, stride=2)
    -- ========================================================================
    load_hex_mem(VEC_DIR & "/case2_downsample_optA/in.hex",  c2_in_we, c2_in_addr, c2_in_data, clk);
    load_hex_mem(VEC_DIR & "/case2_downsample_optA/w1.hex",  c2_w1_we, c2_w1_addr, c2_w1_data, clk);
    load_bn_mem (VEC_DIR & "/case2_downsample_optA/bn1.hex", 8, c2_bn1_we, c2_bn1_sel, c2_bn1_addr, c2_bn1_data, clk);
    load_hex_mem(VEC_DIR & "/case2_downsample_optA/w2.hex",  c2_w2_we, c2_w2_addr, c2_w2_data, clk);
    load_bn_mem (VEC_DIR & "/case2_downsample_optA/bn2.hex", 8, c2_bn2_we, c2_bn2_sel, c2_bn2_addr, c2_bn2_data, clk);

    wait until rising_edge(clk);
    c2_start <= '1';
    wait until rising_edge(clk);
    c2_start <= '0';

    cyc := 0;
    loop
      wait until rising_edge(clk);
      cyc := cyc + 1;
      exit when c2_done = '1';
    end loop;
    report "case2_downsample_optA finished in " & integer'image(cyc) & " clock cycles.";

    check_and_dump(
      "case2_downsample_optA",
      VEC_DIR & "/case2_downsample_optA/golden_fp16.hex",
      VEC_DIR & "/case2_downsample_optA/sim_out.hex",
      72, c2_out_addr, c2_out_data, clk
    );

    -- ========================================================================
    -- Case 3: Downsampling BasicBlock Option B (4x4, C=2->4, stride=2, 1x1 Proj)
    -- ========================================================================
    load_hex_mem(VEC_DIR & "/case3_downsample_optB/in.hex",  c3_in_we, c3_in_addr, c3_in_data, clk);
    load_hex_mem(VEC_DIR & "/case3_downsample_optB/w1.hex",  c3_w1_we, c3_w1_addr, c3_w1_data, clk);
    load_bn_mem (VEC_DIR & "/case3_downsample_optB/bn1.hex", 4, c3_bn1_we, c3_bn1_sel, c3_bn1_addr, c3_bn1_data, clk);
    load_hex_mem(VEC_DIR & "/case3_downsample_optB/w2.hex",  c3_w2_we, c3_w2_addr, c3_w2_data, clk);
    load_bn_mem (VEC_DIR & "/case3_downsample_optB/bn2.hex", 4, c3_bn2_we, c3_bn2_sel, c3_bn2_addr, c3_bn2_data, clk);
    load_hex_mem(VEC_DIR & "/case3_downsample_optB/ws.hex",  c3_ws_we, c3_ws_addr, c3_ws_data, clk);
    load_bn_mem (VEC_DIR & "/case3_downsample_optB/bns.hex", 4, c3_bns_we, c3_bns_sel, c3_bns_addr, c3_bns_data, clk);

    wait until rising_edge(clk);
    c3_start <= '1';
    wait until rising_edge(clk);
    c3_start <= '0';

    cyc := 0;
    loop
      wait until rising_edge(clk);
      cyc := cyc + 1;
      exit when c3_done = '1';
    end loop;
    report "case3_downsample_optB finished in " & integer'image(cyc) & " clock cycles.";

    check_and_dump(
      "case3_downsample_optB",
      VEC_DIR & "/case3_downsample_optB/golden_fp16.hex",
      VEC_DIR & "/case3_downsample_optB/sim_out.hex",
      16, c3_out_addr, c3_out_data, clk
    );

    report "ALL RESNET-32 RESIDUAL BLOCK TEST CASES PASSED!";
    done_all <= true;
    wait;
  end process;
end architecture;
