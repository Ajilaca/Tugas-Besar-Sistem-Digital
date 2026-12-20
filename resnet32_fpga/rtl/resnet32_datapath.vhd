--------------------------------------------------------------------------------
-- resnet32_datapath.vhd                              (urutan kompilasi: 10)
--
-- Seluruh blok datapath pada diagram dan multiplexer memorinya. Semua sinyal
-- kontrol berasal dari controller_fsm; status done dikembalikan ke FSM.
--
--   SW[3:0] -> image_rom_loader -> fm_bank (3 buffer) <-> conv / bn / relu / add
--                                        |
--                                    gpool -> fc -> softmax -> pred
--                                                               |
--                                       result reg -> 2 x seg7 (idx, val)
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.resnet32_pkg.all;

entity resnet32_datapath is
  generic (
    SEG_ACTIVE_LOW : boolean := true;
    WEIGHT_FILE    : string  := "weights.hex";
    PARAM_FILE     : string  := "params.hex"
  );
  port (
    clk         : in  std_logic;
    rst         : in  std_logic;
    img_sel     : in  std_logic_vector(3 downto 0);
    -- kontrol dari FSM
    op          : in  op_t;
    rda_buf     : in  buf_t;
    rdb_buf     : in  buf_t;
    wr_buf      : in  buf_t;
    cfg         : in  layer_cfg_t;
    kernel      : in  natural range 0 to 63;
    load_start  : in  std_logic;
    conv_start  : in  std_logic;
    mm_start    : in  std_logic;
    div_start   : in  std_logic;
    norm_start  : in  std_logic;
    relu_start  : in  std_logic;
    add_start   : in  std_logic;
    gpool_start : in  std_logic;
    fc_start    : in  std_logic;
    smax_start  : in  std_logic;
    pred_start  : in  std_logic;
    show_req    : in  std_logic;
    -- status ke FSM
    load_done   : out std_logic;
    conv_done   : out std_logic;
    bn_done     : out std_logic;
    relu_done   : out std_logic;
    add_done    : out std_logic;
    gpool_done  : out std_logic;
    fc_done     : out std_logic;
    smax_done   : out std_logic;
    pred_done   : out std_logic;
    -- keluaran
    seg_idx     : out std_logic_vector(6 downto 0);   -- 7-segment kelas (idx)
    seg_val     : out std_logic_vector(6 downto 0);   -- 7-segment keyakinan (val)
    result_idx  : out unsigned(3 downto 0);
    result_val  : out unsigned(3 downto 0);
    result_ok   : out std_logic;
    -- debug untuk testbench (dibiarkan open di top level, hilang saat sintesis)
    dbg_pooled  : out pool_array_t;
    dbg_logits  : out logit_array_t;
    dbg_probs   : out prob_array_t
  );
end entity resnet32_datapath;

architecture rtl of resnet32_datapath is
  -- port memori dari tiap unit
  signal ld_wr_en, cv_wr_en, bn_wr_en, rl_wr_en, ad_wr_en : std_logic;
  signal ld_wr_ofs, cv_wr_ofs, bn_wr_ofs, rl_wr_ofs, ad_wr_ofs : ofs_t;
  signal ld_wr_dat, cv_wr_dat, bn_wr_dat, rl_wr_dat, ad_wr_dat : act_t;
  signal cv_rd_ofs, bn_rd_ofs, rl_rd_ofs, ad_rda_ofs, ad_rdb_ofs, gp_rd_ofs : ofs_t;
  signal cv_w_addr, fc_w_addr : waddr_t;
  signal cv_p_addr, bn_p_addr, fc_p_addr : paddr_t;

  -- bus memori setelah multiplexer
  signal rda_ofs, rdb_ofs, wr_ofs : ofs_t;
  signal rda_data, rdb_data, wr_data : act_t;
  signal wr_en   : std_logic;
  signal w_addr  : waddr_t;
  signal w_data  : wgt_t;
  signal p_addr  : paddr_t;
  signal p_data  : prm_t;

  -- kepala jaringan
  signal pooled  : pool_array_t;
  signal logits  : logit_array_t;
  signal probs   : prob_array_t;
  signal pr_idx, pr_val : unsigned(3 downto 0);
  signal pred_done_i    : std_logic;

  -- register hasil
  signal idx_r, val_r : unsigned(3 downto 0) := (others => '0');
  signal ok_r         : std_logic := '0';
  signal show         : std_logic;
begin

  ------------------------------------------------------------- multiplexer
  process (op, cv_rd_ofs, bn_rd_ofs, rl_rd_ofs, ad_rda_ofs, gp_rd_ofs)
  begin
    case op is
      when OP_CONV  => rda_ofs <= cv_rd_ofs;
      when OP_BN    => rda_ofs <= bn_rd_ofs;
      when OP_RELU  => rda_ofs <= rl_rd_ofs;
      when OP_ADD   => rda_ofs <= ad_rda_ofs;
      when OP_GPOOL => rda_ofs <= gp_rd_ofs;
      when others   => rda_ofs <= (others => '0');
    end case;
  end process;
  rdb_ofs <= ad_rdb_ofs;

  process (op, ld_wr_en, ld_wr_ofs, ld_wr_dat, cv_wr_en, cv_wr_ofs, cv_wr_dat,
           bn_wr_en, bn_wr_ofs, bn_wr_dat, rl_wr_en, rl_wr_ofs, rl_wr_dat,
           ad_wr_en, ad_wr_ofs, ad_wr_dat)
  begin
    wr_en   <= '0';
    wr_ofs  <= (others => '0');
    wr_data <= (others => '0');
    case op is
      when OP_LOAD => wr_en <= ld_wr_en; wr_ofs <= ld_wr_ofs; wr_data <= ld_wr_dat;
      when OP_CONV => wr_en <= cv_wr_en; wr_ofs <= cv_wr_ofs; wr_data <= cv_wr_dat;
      when OP_BN   => wr_en <= bn_wr_en; wr_ofs <= bn_wr_ofs; wr_data <= bn_wr_dat;
      when OP_RELU => wr_en <= rl_wr_en; wr_ofs <= rl_wr_ofs; wr_data <= rl_wr_dat;
      when OP_ADD  => wr_en <= ad_wr_en; wr_ofs <= ad_wr_ofs; wr_data <= ad_wr_dat;
      when others  => null;
    end case;
  end process;

  w_addr <= fc_w_addr when op = OP_FC else cv_w_addr;
  p_addr <= fc_p_addr when op = OP_FC else
            bn_p_addr when op = OP_BN else cv_p_addr;

  ------------------------------------------------------------- memori
  u_fm : entity work.fm_bank
    port map (clk => clk,
              rda_buf => rda_buf, rda_ofs => rda_ofs, rda_data => rda_data,
              rdb_buf => rdb_buf, rdb_ofs => rdb_ofs, rdb_data => rdb_data,
              wr_en => wr_en, wr_buf => wr_buf, wr_ofs => wr_ofs, wr_data => wr_data);

  u_wrom : entity work.weight_rom
    generic map (INIT_FILE => WEIGHT_FILE)
    port map (clk => clk, addr => w_addr, data => w_data);

  u_prom : entity work.param_rom
    generic map (INIT_FILE => PARAM_FILE)
    port map (clk => clk, addr => p_addr, data => p_data);

  ------------------------------------------------------------- unit
  u_load : entity work.image_rom_loader
    port map (clk => clk, rst => rst, start => load_start, sel => img_sel, done => load_done,
              wr_en => ld_wr_en, wr_ofs => ld_wr_ofs, wr_data => ld_wr_dat);

  u_conv : entity work.conv_unit
    port map (clk => clk, rst => rst, start => conv_start, cfg => cfg, kernel => kernel,
              done => conv_done, rd_ofs => cv_rd_ofs, rd_data => rda_data,
              wr_en => cv_wr_en, wr_ofs => cv_wr_ofs, wr_data => cv_wr_dat,
              w_addr => cv_w_addr, w_data => w_data, p_addr => cv_p_addr, p_data => p_data);

  u_bn : entity work.bn_unit
    port map (clk => clk, rst => rst, mm_start => mm_start, div_start => div_start,
              norm_start => norm_start, cfg => cfg, kernel => kernel, done => bn_done,
              rd_ofs => bn_rd_ofs, rd_data => rda_data,
              wr_en => bn_wr_en, wr_ofs => bn_wr_ofs, wr_data => bn_wr_dat,
              p_addr => bn_p_addr, p_data => p_data);

  u_relu : entity work.relu_unit
    port map (clk => clk, rst => rst, start => relu_start, cfg => cfg, done => relu_done,
              rd_ofs => rl_rd_ofs, rd_data => rda_data,
              wr_en => rl_wr_en, wr_ofs => rl_wr_ofs, wr_data => rl_wr_dat);

  u_add : entity work.add_unit
    port map (clk => clk, rst => rst, start => add_start, cfg => cfg, done => add_done,
              rda_ofs => ad_rda_ofs, rda_data => rda_data,
              rdb_ofs => ad_rdb_ofs, rdb_data => rdb_data,
              wr_en => ad_wr_en, wr_ofs => ad_wr_ofs, wr_data => ad_wr_dat);

  u_gpool : entity work.gpool_unit
    port map (clk => clk, rst => rst, start => gpool_start, done => gpool_done,
              rd_ofs => gp_rd_ofs, rd_data => rda_data, pooled => pooled);

  u_fc : entity work.fc_unit
    port map (clk => clk, rst => rst, start => fc_start, done => fc_done, pooled => pooled,
              w_addr => fc_w_addr, w_data => w_data, p_addr => fc_p_addr, p_data => p_data,
              logits => logits);

  u_smax : entity work.softmax_unit
    port map (clk => clk, rst => rst, start => smax_start, done => smax_done,
              logits => logits, probs => probs);

  u_pred : entity work.pred_unit
    port map (clk => clk, rst => rst, start => pred_start, done => pred_done_i,
              probs => probs, idx => pr_idx, val => pr_val);

  pred_done <= pred_done_i;

  ------------------------------------------------------------- register hasil
  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        ok_r <= '0';
      elsif pred_done_i = '1' then
        idx_r <= pr_idx;
        val_r <= pr_val;
        ok_r  <= '1';
      end if;
    end if;
  end process;

  result_idx <= idx_r;
  result_val <= val_r;
  result_ok  <= ok_r;
  dbg_pooled <= pooled;
  dbg_logits <= logits;
  dbg_probs  <= probs;

  ------------------------------------------------------------- 7-segment
  -- digit tampil saat IDLE/DONE dan sudah ada hasil; selain itu "-"
  show <= show_req and ok_r;

  u_seg_idx : entity work.seg7_decoder
    generic map (ACTIVE_LOW => SEG_ACTIVE_LOW)
    port map (digit => idx_r, show => show, seg => seg_idx);

  u_seg_val : entity work.seg7_decoder
    generic map (ACTIVE_LOW => SEG_ACTIVE_LOW)
    port map (digit => val_r, show => show, seg => seg_val);

end architecture rtl;
