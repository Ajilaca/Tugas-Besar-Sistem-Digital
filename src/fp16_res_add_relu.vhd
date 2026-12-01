-- Pipelined 2-stage Residual Add + ReLU unit for custom FP16 (1-7-8).
-- Computes: y = ReLU(main_in + skip_in)
-- Throughput: 1 sample/clock, Latency: 2 clocks.
-- Compatible with VHDL-2002.
library ieee;
use ieee.std_logic_1164.all;
use work.fp16_pkg.all;

entity fp16_res_add_relu is
  port (
    clk       : in  std_logic;
    rst       : in  std_logic;
    in_valid  : in  std_logic;
    main_in   : in  fp16_t;
    skip_in   : in  fp16_t;
    out_valid : out std_logic;
    y_out     : out fp16_t
  );
end entity;

architecture rtl of fp16_res_add_relu is
  signal v1   : std_logic := '0';
  signal sum1 : fp16_t    := FP16_ZERO;
  signal v2   : std_logic := '0';
  signal y2   : fp16_t    := FP16_ZERO;
begin
  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        v1 <= '0';
        v2 <= '0';
        y2 <= FP16_ZERO;
      else
        -- Stage 1: residual addition
        v1 <= in_valid;
        if in_valid = '1' then
          sum1 <= fp16_add(main_in, skip_in);
        end if;

        -- Stage 2: ReLU activation
        v2 <= v1;
        if v1 = '1' then
          y2 <= fp16_relu(sum1);
        end if;
      end if;
    end if;
  end process;

  out_valid <= v2;
  y_out     <= y2;
end architecture;
