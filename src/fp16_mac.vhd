-- Registered 2-stage Multiply-Accumulate (MAC) unit for custom FP16 (1-7-8).
-- Stage 1: prod_r <= fp16_mul(a_in, b_in)
-- Stage 2: acc_r  <= fp16_add(acc_r, prod_r)
-- Throughput: 1 MAC/clock, Latency: 2 clocks after last en='1'.
-- Compatible with VHDL-2002.
library ieee;
use ieee.std_logic_1164.all;
use work.fp16_pkg.all;

entity fp16_mac is
  port (
    clk     : in  std_logic;
    rst     : in  std_logic;
    clr     : in  std_logic;
    en      : in  std_logic;
    a_in    : in  fp16_t;
    b_in    : in  fp16_t;
    acc_out : out fp16_t
  );
end entity;

architecture rtl of fp16_mac is
  signal prod_r : fp16_t    := FP16_ZERO;
  signal en_r   : std_logic := '0';
  signal acc_r  : fp16_t    := FP16_ZERO;
begin
  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' or clr = '1' then
        prod_r <= FP16_ZERO;
        en_r   <= '0';
        acc_r  <= FP16_ZERO;
      else
        if en = '1' then
          prod_r <= fp16_mul(a_in, b_in);
          en_r   <= '1';
        else
          en_r   <= '0';
        end if;

        if en_r = '1' then
          acc_r <= fp16_add(acc_r, prod_r);
        end if;
      end if;
    end if;
  end process;

  acc_out <= acc_r;
end architecture;
