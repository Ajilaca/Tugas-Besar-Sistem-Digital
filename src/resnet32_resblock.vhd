-- ResNet-32 Residual BasicBlock in custom FP16 (1 sign, 7 exp, 8 mantissa).
-- Architecture:
--   Conv1 (3x3, stride=STRIDE, pad=1) -> BN1 (explicit) -> ReLU1
--   -> Conv2 (3x3, stride=1, pad=1)   -> BN2 (explicit)
--   -> + Shortcut                     -> ReLU2
--
-- Shortcut modes:
--   USE_PROJ_SHORTCUT = false : CIFAR-10 ResNet-32 Option A
--     - STRIDE=1, C_IN=C_OUT  : Identity shortcut x(c, y, x)
--     - STRIDE=2, C_OUT>C_IN  : Strided subsample x(c, 2*y, 2*x) for c < C_IN,
--                               zero-padded (0.0) for c >= C_IN
--   USE_PROJ_SHORTCUT = true  : Option B 1x1 Conv (stride=STRIDE) + explicit BN
--
-- Memory layout (row-major):
--   Feature maps : idx = (c * H + y) * W + x
--   3x3 Weights  : idx = ((oc * C_in + ic) * 3 + ky) * 3 + kx
--   1x1 Weights  : idx = oc * C_IN + ic
--   BN params    : idx = oc, sel: "00"=gamma, "01"=beta, "10"=mean, "11"=var
--
-- Compatible with VHDL-2002 (GHDL --std=02, ModelSim vcom -2002, Quartus II).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.fp16_pkg.all;

entity resnet32_resblock is
  generic (
    H_IN              : positive := 4;
    W_IN              : positive := 4;
    C_IN              : positive := 4;
    C_OUT             : positive := 4;
    STRIDE            : positive := 1;
    USE_PROJ_SHORTCUT : boolean  := false
  );
  port (
    clk             : in  std_logic;
    rst             : in  std_logic;
    start           : in  std_logic;
    busy            : out std_logic;
    done            : out std_logic;

    -- Input feature map write port
    in_we           : in  std_logic;
    in_addr         : in  unsigned(15 downto 0);
    in_data         : in  fp16_t;

    -- Conv1 weight write port
    w1_we           : in  std_logic;
    w1_addr         : in  unsigned(15 downto 0);
    w1_data         : in  fp16_t;

    -- BN1 parameter write port (sel: 00=gamma, 01=beta, 10=mean, 11=var)
    bn1_we          : in  std_logic;
    bn1_sel         : in  std_logic_vector(1 downto 0);
    bn1_addr        : in  unsigned(7 downto 0);
    bn1_data        : in  fp16_t;

    -- Conv2 weight write port
    w2_we           : in  std_logic;
    w2_addr         : in  unsigned(15 downto 0);
    w2_data         : in  fp16_t;

    -- BN2 parameter write port (sel: 00=gamma, 01=beta, 10=mean, 11=var)
    bn2_we          : in  std_logic;
    bn2_sel         : in  std_logic_vector(1 downto 0);
    bn2_addr        : in  unsigned(7 downto 0);
    bn2_data        : in  fp16_t;

    -- Optional 1x1 projection shortcut write ports (used when USE_PROJ_SHORTCUT=true)
    ws_we           : in  std_logic                     := '0';
    ws_addr         : in  unsigned(15 downto 0)         := (others => '0');
    ws_data         : in  fp16_t                        := FP16_ZERO;
    bns_we          : in  std_logic                     := '0';
    bns_sel         : in  std_logic_vector(1 downto 0)  := "00";
    bns_addr        : in  unsigned(7 downto 0)          := (others => '0');
    bns_data        : in  fp16_t                        := FP16_ZERO;

    -- Output feature map read port & streaming valid output
    out_addr        : in  unsigned(15 downto 0);
    out_data        : out fp16_t;
    out_valid       : out std_logic;
    out_stream_idx  : out unsigned(15 downto 0);
    out_stream_data : out fp16_t
  );
end entity;

architecture rtl of resnet32_resblock is
  constant H_OUT    : positive := (H_IN + STRIDE - 1) / STRIDE;
  constant W_OUT    : positive := (W_IN + STRIDE - 1) / STRIDE;
  constant IN_SIZE  : positive := C_IN * H_IN * W_IN;
  constant OUT_SIZE : positive := C_OUT * H_OUT * W_OUT;
  constant W1_SIZE  : positive := C_OUT * C_IN * 9;
  constant W2_SIZE  : positive := C_OUT * C_OUT * 9;
  constant WS_SIZE  : positive := C_OUT * C_IN;

  -- On-chip feature map & parameter buffers
  signal fmap_in  : fp16_array_t(0 to IN_SIZE - 1)  := (others => FP16_ZERO);
  signal fmap_mid : fp16_array_t(0 to OUT_SIZE - 1) := (others => FP16_ZERO);
  signal fmap_out : fp16_array_t(0 to OUT_SIZE - 1) := (others => FP16_ZERO);

  signal w1_mem   : fp16_array_t(0 to W1_SIZE - 1)  := (others => FP16_ZERO);
  signal w2_mem   : fp16_array_t(0 to W2_SIZE - 1)  := (others => FP16_ZERO);
  signal ws_mem   : fp16_array_t(0 to WS_SIZE - 1)  := (others => FP16_ZERO);

  signal bn1_gamma, bn1_beta, bn1_mean, bn1_var : fp16_array_t(0 to C_OUT - 1) := (others => FP16_ZERO);
  signal bn2_gamma, bn2_beta, bn2_mean, bn2_var : fp16_array_t(0 to C_OUT - 1) := (others => FP16_ZERO);
  signal bns_gamma, bns_beta, bns_mean, bns_var : fp16_array_t(0 to C_OUT - 1) := (others => FP16_ZERO);

  -- Shared arithmetic unit signals
  signal mac_clr      : std_logic := '0';
  signal mac_en       : std_logic := '0';
  signal mac_a        : fp16_t    := FP16_ZERO;
  signal mac_b        : fp16_t    := FP16_ZERO;
  signal mac_acc_out  : fp16_t;

  signal bn_in_valid  : std_logic := '0';
  signal bn_x         : fp16_t    := FP16_ZERO;
  signal bn_gamma     : fp16_t    := FP16_ZERO;
  signal bn_beta      : fp16_t    := FP16_ZERO;
  signal bn_mean      : fp16_t    := FP16_ZERO;
  signal bn_var       : fp16_t    := FP16_ZERO;
  signal bn_out_valid : std_logic;
  signal bn_y_out     : fp16_t;

  signal res_in_valid  : std_logic := '0';
  signal res_main      : fp16_t    := FP16_ZERO;
  signal res_skip      : fp16_t    := FP16_ZERO;
  signal res_out_valid : std_logic;
  signal res_y_out     : fp16_t;

  -- Controller FSM
  type state_t is (
    S_IDLE,
    S_C1_CLR, S_C1_MAC, S_C1_MAC_WAIT1, S_C1_MAC_WAIT2, S_C1_BN_START, S_C1_BN_WAIT,
    S_C2_CLR, S_C2_MAC, S_C2_MAC_WAIT1, S_C2_MAC_WAIT2, S_C2_BN_START, S_C2_BN_WAIT,
    S_SH_CLR, S_SH_MAC, S_SH_MAC_WAIT1, S_SH_MAC_WAIT2, S_SH_BN_START, S_SH_BN_WAIT,
    S_RES_WAIT,
    S_DONE
  );

  signal state    : state_t := S_IDLE;
  signal oc_cnt   : natural range 0 to C_OUT - 1 := 0;
  signal oy_cnt   : natural range 0 to H_OUT - 1 := 0;
  signal ox_cnt   : natural range 0 to W_OUT - 1 := 0;
  signal ic1_cnt  : natural range 0 to C_IN - 1  := 0;
  signal ic2_cnt  : natural range 0 to C_OUT - 1 := 0;
  signal ky_cnt   : natural range 0 to 2         := 0;
  signal kx_cnt   : natural range 0 to 2         := 0;
  signal bn2_hold : fp16_t := FP16_ZERO;

  signal busy_r            : std_logic := '0';
  signal done_r            : std_logic := '0';
  signal out_valid_r       : std_logic := '0';
  signal out_stream_idx_r  : unsigned(15 downto 0) := (others => '0');
  signal out_stream_data_r : fp16_t := FP16_ZERO;
begin

  -- Shared FP16 MAC unit
  u_mac : entity work.fp16_mac
    port map (
      clk     => clk,
      rst     => rst,
      clr     => mac_clr,
      en      => mac_en,
      a_in    => mac_a,
      b_in    => mac_b,
      acc_out => mac_acc_out
    );

  -- Shared 5-stage pipelined explicit BatchNorm unit
  u_bn : entity work.fp16_bn_unit
    port map (
      clk       => clk,
      rst       => rst,
      in_valid  => bn_in_valid,
      x_in      => bn_x,
      gamma_in  => bn_gamma,
      beta_in   => bn_beta,
      mean_in   => bn_mean,
      var_in    => bn_var,
      out_valid => bn_out_valid,
      y_out     => bn_y_out
    );

  -- 2-stage pipelined Residual Add + ReLU unit
  u_res : entity work.fp16_res_add_relu
    port map (
      clk       => clk,
      rst       => rst,
      in_valid  => res_in_valid,
      main_in   => res_main,
      skip_in   => res_skip,
      out_valid => res_out_valid,
      y_out     => res_y_out
    );

  -- External write ports for inputs, weights, and BN parameters
  p_mem_write : process (clk)
    variable addr_i : natural;
  begin
    if rising_edge(clk) then
      if in_we = '1' then
        addr_i := to_integer(in_addr);
        if addr_i < IN_SIZE then
          fmap_in(addr_i) <= in_data;
        end if;
      end if;

      if w1_we = '1' then
        addr_i := to_integer(w1_addr);
        if addr_i < W1_SIZE then
          w1_mem(addr_i) <= w1_data;
        end if;
      end if;

      if bn1_we = '1' then
        addr_i := to_integer(bn1_addr);
        if addr_i < C_OUT then
          case bn1_sel is
            when "00"   => bn1_gamma(addr_i) <= bn1_data;
            when "01"   => bn1_beta(addr_i)  <= bn1_data;
            when "10"   => bn1_mean(addr_i)  <= bn1_data;
            when others => bn1_var(addr_i)   <= bn1_data;
          end case;
        end if;
      end if;

      if w2_we = '1' then
        addr_i := to_integer(w2_addr);
        if addr_i < W2_SIZE then
          w2_mem(addr_i) <= w2_data;
        end if;
      end if;

      if bn2_we = '1' then
        addr_i := to_integer(bn2_addr);
        if addr_i < C_OUT then
          case bn2_sel is
            when "00"   => bn2_gamma(addr_i) <= bn2_data;
            when "01"   => bn2_beta(addr_i)  <= bn2_data;
            when "10"   => bn2_mean(addr_i)  <= bn2_data;
            when others => bn2_var(addr_i)   <= bn2_data;
          end case;
        end if;
      end if;

      if ws_we = '1' then
        addr_i := to_integer(ws_addr);
        if addr_i < WS_SIZE then
          ws_mem(addr_i) <= ws_data;
        end if;
      end if;

      if bns_we = '1' then
        addr_i := to_integer(bns_addr);
        if addr_i < C_OUT then
          case bns_sel is
            when "00"   => bns_gamma(addr_i) <= bns_data;
            when "01"   => bns_beta(addr_i)  <= bns_data;
            when "10"   => bns_mean(addr_i)  <= bns_data;
            when others => bns_var(addr_i)   <= bns_data;
          end case;
        end if;
      end if;
    end if;
  end process;

  -- Output feature map read port
  p_out_read : process (out_addr, fmap_out)
    variable addr_i : natural;
  begin
    addr_i := to_integer(out_addr);
    if addr_i < OUT_SIZE then
      out_data <= fmap_out(addr_i);
    else
      out_data <= FP16_ZERO;
    end if;
  end process;

  -- Main ResNet-32 BasicBlock Controller FSM
  p_fsm : process (clk)
    variable iy      : integer;
    variable ix      : integer;
    variable in_idx  : natural;
    variable w_idx   : natural;
    variable out_idx : natural;
    variable skip_v  : fp16_t;
  begin
    if rising_edge(clk) then
      if rst = '1' then
        state             <= S_IDLE;
        busy_r            <= '0';
        done_r            <= '0';
        mac_clr           <= '1';
        mac_en            <= '0';
        bn_in_valid       <= '0';
        res_in_valid      <= '0';
        out_valid_r       <= '0';
        out_stream_idx_r  <= (others => '0');
        out_stream_data_r <= FP16_ZERO;
        oc_cnt            <= 0;
        oy_cnt            <= 0;
        ox_cnt            <= 0;
        ic1_cnt           <= 0;
        ic2_cnt           <= 0;
        ky_cnt            <= 0;
        kx_cnt            <= 0;
      else
        -- Default single-cycle strobes
        mac_clr      <= '0';
        mac_en       <= '0';
        bn_in_valid  <= '0';
        res_in_valid <= '0';
        done_r       <= '0';
        out_valid_r  <= '0';

        case state is
          when S_IDLE =>
            busy_r <= '0';
            if start = '1' then
              busy_r  <= '1';
              oc_cnt  <= 0;
              oy_cnt  <= 0;
              ox_cnt  <= 0;
              state   <= S_C1_CLR;
            end if;

          -- ============================================================
          -- Phase 1: Conv1 (3x3, stride=STRIDE, pad=1) -> BN1 -> ReLU1
          -- ============================================================
          when S_C1_CLR =>
            mac_clr <= '1';
            ic1_cnt <= 0;
            ky_cnt  <= 0;
            kx_cnt  <= 0;
            state   <= S_C1_MAC;

          when S_C1_MAC =>
            iy := integer(oy_cnt) * STRIDE + integer(ky_cnt) - 1;
            ix := integer(ox_cnt) * STRIDE + integer(kx_cnt) - 1;
            if iy >= 0 and iy < H_IN and ix >= 0 and ix < W_IN then
              in_idx := (ic1_cnt * H_IN + natural(iy)) * W_IN + natural(ix);
              w_idx  := ((oc_cnt * C_IN + ic1_cnt) * 3 + ky_cnt) * 3 + kx_cnt;
              mac_en <= '1';
              mac_a  <= fmap_in(in_idx);
              mac_b  <= w1_mem(w_idx);
            end if;

            if kx_cnt < 2 then
              kx_cnt <= kx_cnt + 1;
            else
              kx_cnt <= 0;
              if ky_cnt < 2 then
                ky_cnt <= ky_cnt + 1;
              else
                ky_cnt <= 0;
                if ic1_cnt < C_IN - 1 then
                  ic1_cnt <= ic1_cnt + 1;
                else
                  state <= S_C1_MAC_WAIT1;
                end if;
              end if;
            end if;

          when S_C1_MAC_WAIT1 =>
            state <= S_C1_MAC_WAIT2;

          when S_C1_MAC_WAIT2 =>
            state <= S_C1_BN_START;

          when S_C1_BN_START =>
            bn_in_valid <= '1';
            bn_x        <= mac_acc_out;
            bn_gamma    <= bn1_gamma(oc_cnt);
            bn_beta     <= bn1_beta(oc_cnt);
            bn_mean     <= bn1_mean(oc_cnt);
            bn_var      <= bn1_var(oc_cnt);
            state       <= S_C1_BN_WAIT;

          when S_C1_BN_WAIT =>
            if bn_out_valid = '1' then
              out_idx := (oc_cnt * H_OUT + oy_cnt) * W_OUT + ox_cnt;
              fmap_mid(out_idx) <= fp16_relu(bn_y_out);

              if ox_cnt < W_OUT - 1 then
                ox_cnt <= ox_cnt + 1;
                state  <= S_C1_CLR;
              else
                ox_cnt <= 0;
                if oy_cnt < H_OUT - 1 then
                  oy_cnt <= oy_cnt + 1;
                  state  <= S_C1_CLR;
                else
                  oy_cnt <= 0;
                  if oc_cnt < C_OUT - 1 then
                    oc_cnt <= oc_cnt + 1;
                    state  <= S_C1_CLR;
                  else
                    oc_cnt <= 0;
                    state  <= S_C2_CLR;
                  end if;
                end if;
              end if;
            end if;

          -- ============================================================
          -- Phase 2: Conv2 (3x3, stride=1, pad=1) -> BN2
          -- ============================================================
          when S_C2_CLR =>
            mac_clr <= '1';
            ic2_cnt <= 0;
            ky_cnt  <= 0;
            kx_cnt  <= 0;
            state   <= S_C2_MAC;

          when S_C2_MAC =>
            iy := integer(oy_cnt) + integer(ky_cnt) - 1;
            ix := integer(ox_cnt) + integer(kx_cnt) - 1;
            if iy >= 0 and iy < H_OUT and ix >= 0 and ix < W_OUT then
              in_idx := (ic2_cnt * H_OUT + natural(iy)) * W_OUT + natural(ix);
              w_idx  := ((oc_cnt * C_OUT + ic2_cnt) * 3 + ky_cnt) * 3 + kx_cnt;
              mac_en <= '1';
              mac_a  <= fmap_mid(in_idx);
              mac_b  <= w2_mem(w_idx);
            end if;

            if kx_cnt < 2 then
              kx_cnt <= kx_cnt + 1;
            else
              kx_cnt <= 0;
              if ky_cnt < 2 then
                ky_cnt <= ky_cnt + 1;
              else
                ky_cnt <= 0;
                if ic2_cnt < C_OUT - 1 then
                  ic2_cnt <= ic2_cnt + 1;
                else
                  state <= S_C2_MAC_WAIT1;
                end if;
              end if;
            end if;

          when S_C2_MAC_WAIT1 =>
            state <= S_C2_MAC_WAIT2;

          when S_C2_MAC_WAIT2 =>
            state <= S_C2_BN_START;

          when S_C2_BN_START =>
            bn_in_valid <= '1';
            bn_x        <= mac_acc_out;
            bn_gamma    <= bn2_gamma(oc_cnt);
            bn_beta     <= bn2_beta(oc_cnt);
            bn_mean     <= bn2_mean(oc_cnt);
            bn_var      <= bn2_var(oc_cnt);
            state       <= S_C2_BN_WAIT;

          when S_C2_BN_WAIT =>
            if bn_out_valid = '1' then
              if USE_PROJ_SHORTCUT then
                bn2_hold <= bn_y_out;
                state    <= S_SH_CLR;
              else
                -- CIFAR-10 ResNet-32 Option A: Identity / Strided subsample + zero-pad
                if oc_cnt < C_IN then
                  in_idx := (oc_cnt * H_IN + (oy_cnt * STRIDE)) * W_IN + (ox_cnt * STRIDE);
                  skip_v := fmap_in(in_idx);
                else
                  skip_v := FP16_ZERO;
                end if;
                res_in_valid <= '1';
                res_main     <= bn_y_out;
                res_skip     <= skip_v;
                state        <= S_RES_WAIT;
              end if;
            end if;

          -- ============================================================
          -- Optional Option B Shortcut: 1x1 Conv (stride=STRIDE) -> BN
          -- ============================================================
          when S_SH_CLR =>
            mac_clr <= '1';
            ic1_cnt <= 0;
            state   <= S_SH_MAC;

          when S_SH_MAC =>
            in_idx := (ic1_cnt * H_IN + (oy_cnt * STRIDE)) * W_IN + (ox_cnt * STRIDE);
            w_idx  := oc_cnt * C_IN + ic1_cnt;
            mac_en <= '1';
            mac_a  <= fmap_in(in_idx);
            mac_b  <= ws_mem(w_idx);

            if ic1_cnt < C_IN - 1 then
              ic1_cnt <= ic1_cnt + 1;
            else
              state <= S_SH_MAC_WAIT1;
            end if;

          when S_SH_MAC_WAIT1 =>
            state <= S_SH_MAC_WAIT2;

          when S_SH_MAC_WAIT2 =>
            state <= S_SH_BN_START;

          when S_SH_BN_START =>
            bn_in_valid <= '1';
            bn_x        <= mac_acc_out;
            bn_gamma    <= bns_gamma(oc_cnt);
            bn_beta     <= bns_beta(oc_cnt);
            bn_mean     <= bns_mean(oc_cnt);
            bn_var      <= bns_var(oc_cnt);
            state       <= S_SH_BN_WAIT;

          when S_SH_BN_WAIT =>
            if bn_out_valid = '1' then
              res_in_valid <= '1';
              res_main     <= bn2_hold;
              res_skip     <= bn_y_out;
              state        <= S_RES_WAIT;
            end if;

          -- ============================================================
          -- Phase 3: Residual Add + ReLU2 -> fmap_out
          -- ============================================================
          when S_RES_WAIT =>
            if res_out_valid = '1' then
              out_idx           := (oc_cnt * H_OUT + oy_cnt) * W_OUT + ox_cnt;
              fmap_out(out_idx) <= res_y_out;
              out_valid_r       <= '1';
              out_stream_idx_r  <= to_unsigned(out_idx, 16);
              out_stream_data_r <= res_y_out;

              if ox_cnt < W_OUT - 1 then
                ox_cnt <= ox_cnt + 1;
                state  <= S_C2_CLR;
              else
                ox_cnt <= 0;
                if oy_cnt < H_OUT - 1 then
                  oy_cnt <= oy_cnt + 1;
                  state  <= S_C2_CLR;
                else
                  oy_cnt <= 0;
                  if oc_cnt < C_OUT - 1 then
                    oc_cnt <= oc_cnt + 1;
                    state  <= S_C2_CLR;
                  else
                    state <= S_DONE;
                  end if;
                end if;
              end if;
            end if;

          when S_DONE =>
            done_r <= '1';
            busy_r <= '0';
            state  <= S_IDLE;
        end case;
      end if;
    end if;
  end process;

  busy            <= busy_r;
  done            <= done_r;
  out_valid       <= out_valid_r;
  out_stream_idx  <= out_stream_idx_r;
  out_stream_data <= out_stream_data_r;
end architecture;
