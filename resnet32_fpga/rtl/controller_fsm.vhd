--------------------------------------------------------------------------------
-- controller_fsm.vhd                                 (urutan kompilasi: 9)
--
-- Unit kontrol. Menghasilkan semua sinyal "SW" pada diagram:
--   * kernel        : pemilih kernel k1..k16 / k1..k32 / k1..k64 (4/5/6 bit)
--   * pulsa start   : menjalankan penghitung piksel (SW 10/8/6 bit) di tiap unit
--   * rd/wr buffer  : memori mana yang dibaca dan ditulis tiap blok
--
-- Alur (sesuai diagram):
--   LOAD   : citra pilihan switch -> buffer P
--   Stage 1: CONV (16 kernel)                                    P -> X
--   Tiap blok residual Stage 2/3/4 (layer conv1 lalu conv2):
--     conv1: CONV (per kernel) X -> P, BN (per kanal) P, RELU P
--     conv2: CONV (per kernel) P -> Q, BN (per kanal) Q,
--            ADD Q + X -> P, lalu tukar peran X <-> P
--            RELU X bila relu_after_add (blok ke-5 tiap stage, atau tiap blok
--            bila RELU_EACH_BLOCK = true)
--   GPOOL X -> FC -> SOFTMAX -> PRED -> DONE
--
-- BN per kanal: MM (comp min/max) -> DIV (1/(max-min)) -> NORM, untuk k = 0..Cout-1.
-- Setiap unit menerima pulsa start (state *_GO) dan membalas pulsa done (state *_W).
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.resnet32_pkg.all;

entity controller_fsm is
  port (
    clk         : in  std_logic;
    rst         : in  std_logic;
    start       : in  std_logic;
    -- status dari datapath
    load_done   : in  std_logic;
    conv_done   : in  std_logic;
    bn_done     : in  std_logic;
    relu_done   : in  std_logic;
    add_done    : in  std_logic;
    gpool_done  : in  std_logic;
    fc_done     : in  std_logic;
    smax_done   : in  std_logic;
    pred_done   : in  std_logic;
    -- kontrol ke datapath
    op          : out op_t;
    rda_buf     : out buf_t;
    rdb_buf     : out buf_t;
    wr_buf      : out buf_t;
    cfg         : out layer_cfg_t;
    kernel      : out natural range 0 to 63;
    load_start  : out std_logic;
    conv_start  : out std_logic;
    mm_start    : out std_logic;
    div_start   : out std_logic;
    norm_start  : out std_logic;
    relu_start  : out std_logic;
    add_start   : out std_logic;
    gpool_start : out std_logic;
    fc_start    : out std_logic;
    smax_start  : out std_logic;
    pred_start  : out std_logic;
    -- status
    show_req    : out std_logic;
    busy        : out std_logic;
    done        : out std_logic;
    layer_dbg   : out natural range 0 to NUM_CONV - 1
  );
end entity controller_fsm;

architecture rtl of controller_fsm is

  type state_t is (
    S_IDLE,
    S_LOAD_GO,  S_LOAD_W,
    S_CONV_GO,  S_CONV_W,
    S_MM_GO,    S_MM_W,
    S_DIV_GO,   S_DIV_W,
    S_NORM_GO,  S_NORM_W,
    S_POST,
    S_RELU1_GO, S_RELU1_W,
    S_ADD_GO,   S_ADD_W,
    S_RELU2_GO, S_RELU2_W,
    S_NEXT,
    S_GPOOL_GO, S_GPOOL_W,
    S_FC_GO,    S_FC_W,
    S_SMAX_GO,  S_SMAX_W,
    S_PRED_GO,  S_PRED_W,
    S_DONE
  );

  signal st    : state_t := S_IDLE;
  signal L     : natural range 0 to NUM_CONV - 1 := 0;
  signal k     : natural range 0 to 63 := 0;
  signal rX    : buf_t := "00";     -- input blok (shortcut)
  signal rP    : buf_t := "01";
  signal rQ    : buf_t := "10";
  signal c     : layer_cfg_t;
  signal src_b : buf_t;             -- buffer sumber CONV
  signal dst_b : buf_t;             -- buffer tujuan CONV (juga BN)
begin

  c         <= LAYER_TABLE(L);
  cfg       <= c;
  kernel    <= k;
  layer_dbg <= L;

  -- Peran buffer tiap jenis layer
  src_b <= rP when c.kind = K_STEM or c.kind = K_CONV2 else rX;
  dst_b <= rX when c.kind = K_STEM else
           rP when c.kind = K_CONV1 else rQ;

  ------------------------------------------------------------------ transisi
  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        st <= S_IDLE;
        L  <= 0;
        k  <= 0;
        rX <= "00"; rP <= "01"; rQ <= "10";
      else
        case st is
          when S_IDLE =>
            L  <= 0;
            k  <= 0;
            rX <= "00"; rP <= "01"; rQ <= "10";
            if start = '1' then
              st <= S_LOAD_GO;
            end if;

          when S_LOAD_GO => st <= S_LOAD_W;
          when S_LOAD_W  =>
            if load_done = '1' then
              st <= S_CONV_GO;
            end if;

          -- CONV: satu kanal keluaran per pulsa, kernel k = 0..Cout-1
          when S_CONV_GO => st <= S_CONV_W;
          when S_CONV_W  =>
            if conv_done = '1' then
              if k = c.out_ch - 1 then
                k <= 0;
                if c.has_bn then
                  st <= S_MM_GO;
                else
                  st <= S_POST;
                end if;
              else
                k  <= k + 1;
                st <= S_CONV_GO;
              end if;
            end if;

          -- BN per kanal: comp min/max -> pembagi -> normalisasi
          when S_MM_GO   => st <= S_MM_W;
          when S_MM_W    =>
            if bn_done = '1' then
              st <= S_DIV_GO;
            end if;
          when S_DIV_GO  => st <= S_DIV_W;
          when S_DIV_W   =>
            if bn_done = '1' then
              st <= S_NORM_GO;
            end if;
          when S_NORM_GO => st <= S_NORM_W;
          when S_NORM_W  =>
            if bn_done = '1' then
              if k = c.out_ch - 1 then
                k  <= 0;
                st <= S_POST;
              else
                k  <= k + 1;
                st <= S_MM_GO;
              end if;
            end if;

          -- setelah Conv(-BN): ReLU (conv1), ADD (conv2), atau langsung (stem)
          when S_POST =>
            case c.kind is
              when K_STEM  => st <= S_NEXT;
              when K_CONV1 => st <= S_RELU1_GO;
              when K_CONV2 => st <= S_ADD_GO;
            end case;

          when S_RELU1_GO => st <= S_RELU1_W;
          when S_RELU1_W  =>
            if relu_done = '1' then
              st <= S_NEXT;
            end if;

          when S_ADD_GO => st <= S_ADD_W;
          when S_ADD_W  =>
            if add_done = '1' then
              rX <= rP;                      -- hasil ADD menjadi input blok berikutnya
              rP <= rX;
              if c.relu_after_add then
                st <= S_RELU2_GO;
              else
                st <= S_NEXT;
              end if;
            end if;

          when S_RELU2_GO => st <= S_RELU2_W;
          when S_RELU2_W  =>
            if relu_done = '1' then
              st <= S_NEXT;
            end if;

          when S_NEXT =>
            if L = NUM_CONV - 1 then
              st <= S_GPOOL_GO;
            else
              L  <= L + 1;
              st <= S_CONV_GO;
            end if;

          when S_GPOOL_GO => st <= S_GPOOL_W;
          when S_GPOOL_W  =>
            if gpool_done = '1' then
              st <= S_FC_GO;
            end if;
          when S_FC_GO    => st <= S_FC_W;
          when S_FC_W     =>
            if fc_done = '1' then
              st <= S_SMAX_GO;
            end if;
          when S_SMAX_GO  => st <= S_SMAX_W;
          when S_SMAX_W   =>
            if smax_done = '1' then
              st <= S_PRED_GO;
            end if;
          when S_PRED_GO  => st <= S_PRED_W;
          when S_PRED_W   =>
            if pred_done = '1' then
              st <= S_DONE;
            end if;

          when S_DONE =>
            if start = '0' then
              st <= S_IDLE;
            end if;
        end case;
      end if;
    end if;
  end process;

  ------------------------------------------------------------------ keluaran
  load_start  <= to_sl(st = S_LOAD_GO);
  conv_start  <= to_sl(st = S_CONV_GO);
  mm_start    <= to_sl(st = S_MM_GO);
  div_start   <= to_sl(st = S_DIV_GO);
  norm_start  <= to_sl(st = S_NORM_GO);
  relu_start  <= to_sl(st = S_RELU1_GO or st = S_RELU2_GO);
  add_start   <= to_sl(st = S_ADD_GO);
  gpool_start <= to_sl(st = S_GPOOL_GO);
  fc_start    <= to_sl(st = S_FC_GO);
  smax_start  <= to_sl(st = S_SMAX_GO);
  pred_start  <= to_sl(st = S_PRED_GO);

  process (st, src_b, dst_b, rX, rP, rQ)
  begin
    op      <= OP_NONE;
    rda_buf <= "11";
    rdb_buf <= "11";
    wr_buf  <= "11";
    case st is
      when S_LOAD_GO | S_LOAD_W =>
        op <= OP_LOAD;  wr_buf <= rP;
      when S_CONV_GO | S_CONV_W =>
        op <= OP_CONV;  rda_buf <= src_b;  wr_buf <= dst_b;
      when S_MM_GO | S_MM_W | S_DIV_GO | S_DIV_W | S_NORM_GO | S_NORM_W =>
        op <= OP_BN;    rda_buf <= dst_b;  wr_buf <= dst_b;
      when S_RELU1_GO | S_RELU1_W =>
        op <= OP_RELU;  rda_buf <= rP;     wr_buf <= rP;
      when S_ADD_GO | S_ADD_W =>
        op <= OP_ADD;   rda_buf <= rQ;     rdb_buf <= rX;  wr_buf <= rP;
      when S_RELU2_GO | S_RELU2_W =>
        op <= OP_RELU;  rda_buf <= rX;     wr_buf <= rX;
      when S_GPOOL_GO | S_GPOOL_W =>
        op <= OP_GPOOL; rda_buf <= rX;
      when S_FC_GO | S_FC_W =>
        op <= OP_FC;
      when others =>
        null;
    end case;
  end process;

  show_req <= to_sl(st = S_IDLE or st = S_DONE);
  busy     <= to_sl(st /= S_IDLE and st /= S_DONE);
  done     <= to_sl(st = S_DONE);

end architecture rtl;
