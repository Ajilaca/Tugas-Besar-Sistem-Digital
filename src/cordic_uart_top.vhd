-- UART front-end for the hyperbolic CORDIC (8N1).
--   PC -> FPGA : 2 bytes  z   = signed Q2.14, big-endian (MSB first)
--   FPGA -> PC : 4 bytes  cosh(z) MSB,LSB, sinh(z) MSB,LSB  (signed Q2.14)
-- z is clamped to +-1.1 rad (CORDIC convergence limit is 1.118).
-- led(0)=activity (toggles per request), led(1)=input was clamped.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity cordic_uart_top is
  generic (
    CLK_HZ : positive := 50_000_000;
    BAUD   : positive := 115_200
  );
  port (
    clk     : in  std_logic;
    rst_n   : in  std_logic;     -- active-low push button
    uart_rx : in  std_logic;     -- from USB-TTL TXD
    uart_tx : out std_logic;     -- to   USB-TTL RXD
    led     : out std_logic_vector(1 downto 0)
  );
end entity;

architecture rtl of cordic_uart_top is
  constant CPB    : positive := CLK_HZ / BAUD;
  constant W      : positive := 20;
  constant FRAC   : positive := 17;
  constant LIM    : integer  := 18022;   -- round(1.1 * 2^14)

  signal rst, rst_s1, rst_s2 : std_logic;
  signal rx_v, tx_start, tx_busy : std_logic;
  signal rx_d, tx_d : std_logic_vector(7 downto 0);

  signal c_in_valid, c_out_valid : std_logic := '0';
  signal c_z : signed(W-1 downto 0) := (others => '0');
  signal c_cosh, c_sinh : signed(W-1 downto 0);

  type st_t is (S_B1, S_B2, S_WAIT, S_SEND);
  signal st      : st_t := S_B1;
  signal hi      : std_logic_vector(7 downto 0) := (others => '0');
  signal res     : std_logic_vector(31 downto 0) := (others => '0');
  signal nsent   : natural range 0 to 4 := 0;
  signal tx_wait : std_logic := '0';
  signal act, clamped : std_logic := '0';

  function q14(v : signed) return std_logic_vector is   -- Q3.17 -> Q2.14
    variable t : signed(15 downto 0);
  begin
    t := resize(shift_right(v, FRAC - 14), 16);
    return std_logic_vector(t);
  end function;
begin
  -- reset synchroniser
  process (clk) begin
    if rising_edge(clk) then
      rst_s1 <= not rst_n; rst_s2 <= rst_s1; rst <= rst_s2;
    end if;
  end process;

  u_rx : entity work.uart_rx generic map (CPB) port map (clk, rst, uart_rx, rx_v, rx_d);
  u_tx : entity work.uart_tx generic map (CPB) port map (clk, rst, tx_start, tx_d, tx_busy, uart_tx);

  u_cordic : entity work.cordic_hyp
    generic map (W => W, FRAC => FRAC, STAGES => 16)
    port map (clk, rst, c_in_valid, c_z, c_out_valid, c_cosh, c_sinh);

  process (clk)
    variable zi : integer;
  begin
    if rising_edge(clk) then
      c_in_valid <= '0';
      tx_start   <= '0';
      if rst = '1' then
        st <= S_B1; act <= '0'; clamped <= '0';
      else
        case st is
          when S_B1 =>
            if rx_v = '1' then hi <= rx_d; st <= S_B2; end if;
          when S_B2 =>
            if rx_v = '1' then
              zi := to_integer(signed(hi & rx_d));
              clamped <= '0';
              if zi > LIM then zi := LIM; clamped <= '1';
              elsif zi < -LIM then zi := -LIM; clamped <= '1'; end if;
              c_z        <= shift_left(to_signed(zi, W), FRAC - 14);
              c_in_valid <= '1';
              st         <= S_WAIT;
            end if;
          when S_WAIT =>
            if c_out_valid = '1' then
              res   <= q14(c_cosh) & q14(c_sinh);
              nsent <= 0; tx_wait <= '0';
              st    <= S_SEND;
            end if;
          when S_SEND =>
            if tx_wait = '0' and tx_busy = '0' then
              if nsent = 4 then
                act <= not act; st <= S_B1;
              else
                tx_d     <= res(31 - 8*nsent downto 24 - 8*nsent);
                tx_start <= '1';
                tx_wait  <= '1';          -- wait one clk for busy to rise
                nsent    <= nsent + 1;
              end if;
            elsif tx_wait = '1' then
              tx_wait <= '0';
            end if;
        end case;
      end if;
    end if;
  end process;

  led <= clamped & act;
end architecture;
