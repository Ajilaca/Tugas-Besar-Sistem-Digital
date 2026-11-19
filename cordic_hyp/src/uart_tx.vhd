library ieee;
use ieee.std_logic_1164.all;

entity uart_tx is
  generic (CLKS_PER_BIT : positive := 434);
  port (
    clk, rst : in  std_logic;
    start    : in  std_logic;                    -- pulse, ignored while busy
    data     : in  std_logic_vector(7 downto 0);
    busy     : out std_logic;
    tx       : out std_logic
  );
end entity;

architecture rtl of uart_tx is
  signal active : std_logic := '0';
  signal cnt    : natural range 0 to CLKS_PER_BIT - 1 := 0;
  signal idx    : natural range 0 to 9 := 0;
  signal frame  : std_logic_vector(9 downto 0) := (others => '1');
begin
  busy <= active;
  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        active <= '0'; tx <= '1';
      elsif active = '0' then
        tx <= '1';
        if start = '1' then
          frame  <= '1' & data & '0';           -- stop, data, start
          active <= '1'; cnt <= 0; idx <= 0;
        end if;
      else
        tx <= frame(idx);
        if cnt = CLKS_PER_BIT - 1 then
          cnt <= 0;
          if idx = 9 then active <= '0'; else idx <= idx + 1; end if;
        else
          cnt <= cnt + 1;
        end if;
      end if;
    end if;
  end process;
end architecture;
