library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity uart_rx is
  generic (CLKS_PER_BIT : positive := 434);
  port (
    clk, rst : in  std_logic;
    rx       : in  std_logic;
    valid    : out std_logic;                    -- 1-clk pulse
    data     : out std_logic_vector(7 downto 0)
  );
end entity;

architecture rtl of uart_rx is
  type st_t is (IDLE, START, BITS, STOP);
  signal st    : st_t := IDLE;
  signal sync  : std_logic_vector(1 downto 0) := "11";
  signal cnt   : natural range 0 to CLKS_PER_BIT - 1 := 0;
  signal idx   : natural range 0 to 7 := 0;
  signal sh    : std_logic_vector(7 downto 0) := (others => '0');
begin
  process (clk)
  begin
    if rising_edge(clk) then
      sync  <= sync(0) & rx;
      valid <= '0';
      if rst = '1' then
        st <= IDLE;
      else
        case st is
          when IDLE =>
            cnt <= 0; idx <= 0;
            if sync(1) = '0' then st <= START; end if;
          when START =>                         -- verify start bit at its middle
            if cnt = CLKS_PER_BIT / 2 - 1 then
              cnt <= 0;
              if sync(1) = '0' then st <= BITS; else st <= IDLE; end if;
            else
              cnt <= cnt + 1;
            end if;
          when BITS =>
            if cnt = CLKS_PER_BIT - 1 then
              cnt <= 0;
              sh  <= sync(1) & sh(7 downto 1);  -- LSB first
              if idx = 7 then st <= STOP; else idx <= idx + 1; end if;
            else
              cnt <= cnt + 1;
            end if;
          when STOP =>
            if cnt = CLKS_PER_BIT - 1 then
              cnt <= 0; st <= IDLE;
              if sync(1) = '1' then valid <= '1'; data <= sh; end if;
            else
              cnt <= cnt + 1;
            end if;
        end case;
      end if;
    end if;
  end process;
end architecture;
