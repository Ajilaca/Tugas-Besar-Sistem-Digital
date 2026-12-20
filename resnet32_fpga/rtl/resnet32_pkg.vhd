--------------------------------------------------------------------------------
-- resnet32_pkg.vhd                                   (urutan kompilasi: 1)
--
-- Konstanta, tipe, dan tabel layer akselerator ResNet-32 sesuai diagram
-- "Resnet Architecture" (Block Diagram EL2002):
--
--   (1) Stage 1 : input 32x32x1 (kanal R), padding, Conv 3x3, 16 kernel
--   (2) Stage 2 : Conv-BN-ReLU-Conv-BN-ADD, 16 kernel, 32x32
--   (3)           ulangi (2) 5x, lalu ReLU
--   (4) Stage 3 : sama, 32 kernel, 16x16  (konvolusi pertama stride 2)
--   (5)           ulangi (4) 5x, lalu ReLU
--   (6) Stage 4 : sama, 64 kernel, 8x8    (konvolusi pertama stride 2)
--   (7)           ulangi (6) 5x, lalu ReLU  -> 8x8x64
--   (8) Global pooling : comp max per kanal -> 1x1x64
--   (9) FC layer       : MUL + ADD, w1..w10, b1..b10 -> 10 nilai
--  (10) Softmax        -> 10 nilai
--  (11) Final prediction : comp max -> val dan idx -> dua 7-segment
--
-- Format bilangan (fixed point, two's complement):
--   aktivasi  : 16 bit, Q7.8  (nilai = raw / 256)
--   bobot     :  8 bit, Q1.6  (nilai = raw / 64)
--   bias, gamma, beta : 16 bit, Q7.8
--   piksel R  : raw = byte (0..255), yaitu nilai 0 .. 255/256
--   probabilitas softmax : 17 bit tak bertanda, Q0.16
-- Semua pergeseran kanan bersifat floor (aritmetik). golden_model.py meniru
-- aritmetika ini secara bit-exact.
--
-- Tata letak feature map di buffer (CHW): ofs = c*D*D + y*D + x
-- Tata letak bobot konv di weight ROM  : w_base + ((k*Cin + c)*3 + ky)*3 + kx
--   (sama dengan urutan tensor PyTorch weight[k][c][ky][kx])
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package resnet32_pkg is

  ---------------------------------------------------------------- arsitektur
  constant IMG_DIM     : natural := 32;
  constant IMG_PIX     : natural := IMG_DIM * IMG_DIM;  -- 1.024 byte per citra (R)
  constant NUM_CONV    : natural := 31;                 -- 1 stem + 3 stage x 5 blok x 2
  constant NUM_CLASSES : natural := 10;
  constant POOL_CH     : natural := 64;
  constant POOL_DL     : natural := 3;                  -- peta akhir 8x8

  -- Penempatan ReLU setelah ADD:
  --   false : ikuti diagram, "do part 5x then ReLU" (ReLU sekali di akhir stage)
  --   true  : ResNet standar, ReLU setelah setiap ADD
  -- Model latih (train_resnet32.py) dan golden_model.py harus memakai nilai sama.
  constant RELU_EACH_BLOCK : boolean := false;

  ---------------------------------------------------------- format bilangan
  constant ACT_W       : natural := 16;
  constant ACT_FRAC    : natural := 8;
  constant WGT_W       : natural := 8;
  constant WGT_FRAC    : natural := 6;
  constant ACC_W       : natural := 40;
  constant RECIP_SHIFT : natural := 24;                 -- recip = floor(2^24 / (max-min))
  constant RECIP_W     : natural := RECIP_SHIFT + 1;
  constant NORM_SHIFT  : natural := 16;                 -- n = ((x-min)*recip) >> 16  (Q7.8)
  constant NORM_W      : natural := 10;                 -- n berada di 0..256
  constant EXP_W       : natural := 16;                 -- LUT exp, Q0.16
  constant SUM_W       : natural := 20;                 -- jumlah 10 nilai exp
  constant PROB_W      : natural := 17;                 -- probabilitas, Q0.16

  ------------------------------------------------------------------- memori
  constant FM_OFS_W  : natural := 14;                   -- 16.384 kata per buffer
  constant FM_DEPTH  : natural := 2**FM_OFS_W;
  constant W_ADDR_W  : natural := 19;
  constant P_ADDR_W  : natural := 11;
  constant P_W       : natural := 3 * ACT_W;            -- {bias, gamma, beta}

  -- Jumlah bobot konv: 9 * (1*16 + 10*16*16 + 16*32 + 9*32*32 + 32*64 + 9*64*64)
  constant FC_W_BASE : natural := 460944;               -- awal bobot FC (10 x 64)
  constant W_DEPTH   : natural := FC_W_BASE + NUM_CLASSES * POOL_CH;   -- 461.584
  -- Jumlah parameter per kanal: 16 + 10*16 + 10*32 + 10*64
  constant FC_P_BASE : natural := 1136;                 -- awal bias FC
  constant P_DEPTH   : natural := FC_P_BASE + NUM_CLASSES;            -- 1.146

  --------------------------------------------------------------------- tipe
  subtype act_t   is signed(ACT_W - 1 downto 0);
  subtype wgt_t   is signed(WGT_W - 1 downto 0);
  subtype buf_t   is std_logic_vector(1 downto 0);
  subtype ofs_t   is unsigned(FM_OFS_W - 1 downto 0);
  subtype waddr_t is unsigned(W_ADDR_W - 1 downto 0);
  subtype paddr_t is unsigned(P_ADDR_W - 1 downto 0);
  subtype prm_t   is std_logic_vector(P_W - 1 downto 0);
  subtype prob_t  is unsigned(PROB_W - 1 downto 0);

  constant ACT_MAX : act_t := to_signed(2**(ACT_W - 1) - 1, ACT_W);
  constant ACT_MIN : act_t := to_signed(-2**(ACT_W - 1), ACT_W);

  type pool_array_t  is array (0 to POOL_CH - 1) of act_t;
  type logit_array_t is array (0 to NUM_CLASSES - 1) of act_t;
  type prob_array_t  is array (0 to NUM_CLASSES - 1) of prob_t;

  -- Unit yang sedang memakai memori (dipilih FSM, dipakai multiplexer datapath)
  type op_t is (OP_NONE, OP_LOAD, OP_CONV, OP_BN, OP_RELU, OP_ADD, OP_GPOOL, OP_FC);

  -- Konfigurasi satu layer konvolusi
  type layer_kind_t is (K_STEM, K_CONV1, K_CONV2);
  type layer_cfg_t is record
    kind           : layer_kind_t;
    in_ch          : natural range 0 to 64;
    out_ch         : natural range 0 to 64;
    in_dl          : natural range 0 to 5;     -- log2 sisi peta masukan
    out_dl         : natural range 0 to 5;     -- log2 sisi peta keluaran
    stride2        : boolean;
    has_bn         : boolean;                  -- diikuti BN (semua kecuali stem)
    relu_after_add : boolean;                  -- K_CONV2: ReLU setelah ADD
    sc_ch          : natural range 0 to 64;    -- K_CONV2: kanal input blok (shortcut)
    sc_dl          : natural range 0 to 5;     -- K_CONV2: log2 sisi input blok
    sc_down        : boolean;                  -- K_CONV2: shortcut perlu subsampling
    w_base         : natural range 0 to 2**W_ADDR_W - 1;
    p_base         : natural range 0 to 2**P_ADDR_W - 1;
  end record;
  type layer_table_t is array (0 to NUM_CONV - 1) of layer_cfg_t;

  ---------------------------------------------------------------- fungsi
  function sat_act   (x : signed) return act_t;
  function to_sl     (b : boolean) return std_logic;
  function shl       (v : natural; s : natural; w : natural) return unsigned;
  function prm_bias  (p : prm_t) return act_t;
  function prm_gamma (p : prm_t) return act_t;
  function prm_beta  (p : prm_t) return act_t;
  function build_layer_table return layer_table_t;

  constant LAYER_TABLE : layer_table_t;

end package resnet32_pkg;

--------------------------------------------------------------------------------
package body resnet32_pkg is

  -- Saturasi ke rentang aktivasi 16 bit
  function sat_act (x : signed) return act_t is
  begin
    if x > resize(ACT_MAX, x'length) then
      return ACT_MAX;
    elsif x < resize(ACT_MIN, x'length) then
      return ACT_MIN;
    else
      return resize(x, ACT_W);
    end if;
  end function sat_act;

  function to_sl (b : boolean) return std_logic is
  begin
    if b then
      return '1';
    else
      return '0';
    end if;
  end function to_sl;

  -- v * 2^s sebagai unsigned lebar w (pergeseran, bukan perkalian)
  function shl (v : natural; s : natural; w : natural) return unsigned is
  begin
    return shift_left(to_unsigned(v, w), s);
  end function shl;

  -- Satu kata parameter = {bias[47:32], gamma[31:16], beta[15:0]}
  function prm_bias (p : prm_t) return act_t is
  begin
    return signed(p(3 * ACT_W - 1 downto 2 * ACT_W));
  end function prm_bias;

  function prm_gamma (p : prm_t) return act_t is
  begin
    return signed(p(2 * ACT_W - 1 downto ACT_W));
  end function prm_gamma;

  function prm_beta (p : prm_t) return act_t is
  begin
    return signed(p(ACT_W - 1 downto 0));
  end function prm_beta;

  function build_layer_table return layer_table_t is
    variable t    : layer_table_t;
    variable n    : natural := 0;
    variable w    : natural := 0;
    variable p    : natural := 0;
    variable ch   : natural;
    variable dl   : natural;
    variable cin  : natural;
    variable idl  : natural;
    variable down : boolean;
  begin
    -- Stage 1: konvolusi awal 32x32x1 -> 32x32x16, tanpa BN dan ReLU
    t(0) := (kind => K_STEM, in_ch => 1, out_ch => 16, in_dl => 5, out_dl => 5,
             stride2 => false, has_bn => false, relu_after_add => false,
             sc_ch => 0, sc_dl => 0, sc_down => false, w_base => 0, p_base => 0);
    w := 9 * 1 * 16;
    p := 16;
    n := 1;

    -- Stage 2, 3, 4: masing-masing 5 blok residual
    for s in 0 to 2 loop
      ch := 16 * 2**s;
      dl := 5 - s;
      for j in 0 to 4 loop
        down := (s > 0) and (j = 0);
        if down then
          cin := ch / 2;
          idl := dl + 1;
        else
          cin := ch;
          idl := dl;
        end if;

        -- Conv pertama blok (diikuti BN dan ReLU)
        t(n) := (kind => K_CONV1, in_ch => cin, out_ch => ch, in_dl => idl, out_dl => dl,
                 stride2 => down, has_bn => true, relu_after_add => false,
                 sc_ch => 0, sc_dl => 0, sc_down => false, w_base => w, p_base => p);
        w := w + 9 * cin * ch;
        p := p + ch;
        n := n + 1;

        -- Conv kedua blok (diikuti BN dan ADD dengan input blok)
        t(n) := (kind => K_CONV2, in_ch => ch, out_ch => ch, in_dl => dl, out_dl => dl,
                 stride2 => false, has_bn => true,
                 relu_after_add => RELU_EACH_BLOCK or (j = 4),
                 sc_ch => cin, sc_dl => idl, sc_down => down, w_base => w, p_base => p);
        w := w + 9 * ch * ch;
        p := p + ch;
        n := n + 1;
      end loop;
    end loop;

    assert w = FC_W_BASE report "FC_W_BASE tidak cocok dengan tabel layer" severity failure;
    assert p = FC_P_BASE report "FC_P_BASE tidak cocok dengan tabel layer" severity failure;
    return t;
  end function build_layer_table;

  constant LAYER_TABLE : layer_table_t := build_layer_table;

end package body resnet32_pkg;
