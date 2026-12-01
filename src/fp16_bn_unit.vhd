-- Pipelined 5-stage Explicit Batch Normalization unit for custom FP16 (1-7-8).
-- Computes: y = gamma * ((x - mean) / sqrt(var + eps)) + beta
-- Throughput: 1 sample/clock, Latency: 5 clocks.
-- Compatible with VHDL-2002.
library ieee;
use ieee.std_logic_1164.all;
use work.fp16_pkg.all;

entity fp16_bn_unit is
  port (
    clk       : in  std_logic;
    rst       : in  std_logic;
    in_valid  : in  std_logic;
    x_in      : in  fp16_t;
    gamma_in  : in  fp16_t;
    beta_in   : in  fp16_t;
    mean_in   : in  fp16_t;
    var_in    : in  fp16_t;
    out_valid : out std_logic;
    y_out     : out fp16_t
  );
end entity;

architecture rtl of fp16_bn_unit is
  -- Stage 1 registers
  signal v1       : std_logic := '0';
  signal diff1    : fp16_t := FP16_ZERO;
  signal vareps1  : fp16_t := FP16_ZERO;
  signal gamma1   : fp16_t := FP16_ZERO;
  signal beta1    : fp16_t := FP16_ZERO;

  -- Stage 2 registers
  signal v2       : std_logic := '0';
  signal diff2    : fp16_t := FP16_ZERO;
  signal std2     : fp16_t := FP16_ZERO;
  signal gamma2   : fp16_t := FP16_ZERO;
  signal beta2    : fp16_t := FP16_ZERO;

  -- Stage 3 registers
  signal v3       : std_logic := '0';
  signal norm3    : fp16_t := FP16_ZERO;
  signal gamma3   : fp16_t := FP16_ZERO;
  signal beta3    : fp16_t := FP16_ZERO;

  -- Stage 4 registers
  signal v4       : std_logic := '0';
  signal scaled4  : fp16_t := FP16_ZERO;
  signal beta4    : fp16_t := FP16_ZERO;

  -- Stage 5 registers
  signal v5       : std_logic := '0';
  signal y5       : fp16_t := FP16_ZERO;
begin
  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        v1 <= '0';
        v2 <= '0';
        v3 <= '0';
        v4 <= '0';
        v5 <= '0';
        y5 <= FP16_ZERO;
      else
        -- Stage 1: diff = x - mean, var_eps = var + eps
        v1 <= in_valid;
        if in_valid = '1' then
          diff1   <= fp16_sub(x_in, mean_in);
          vareps1 <= fp16_add(var_in, FP16_BN_EPS);
          gamma1  <= gamma_in;
          beta1   <= beta_in;
        end if;

        -- Stage 2: std_dev = sqrt(var + eps)
        v2 <= v1;
        if v1 = '1' then
          diff2  <= diff1;
          std2   <= fp16_sqrt(vareps1);
          gamma2 <= gamma1;
          beta2  <= beta1;
        end if;

        -- Stage 3: norm = diff / std_dev
        v3 <= v2;
        if v2 = '1' then
          norm3  <= fp16_div(diff2, std2);
          gamma3 <= gamma2;
          beta3  <= beta2;
        end if;

        -- Stage 4: scaled = norm * gamma
        v4 <= v3;
        if v3 = '1' then
          scaled4 <= fp16_mul(norm3, gamma3);
          beta4   <= beta3;
        end if;

        -- Stage 5: y = scaled + beta
        v5 <= v4;
        if v4 = '1' then
          y5 <= fp16_add(scaled4, beta4);
        end if;
      end if;
    end if;
  end process;

  out_valid <= v5;
  y_out     <= y5;
end architecture;
