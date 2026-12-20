library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity layer1_conv1_fsm is
    port (
        clk           : in  std_logic;
        rst_n         : in  std_logic;
        start         : in  std_logic;
        mul_done      : in  std_logic;

        en_param      : out std_logic;

        in_row        : out unsigned(3 downto 0); -- 0..9
        in_col        : out unsigned(3 downto 0); -- 0..9
        in_pad_zero   : out std_logic;

        out_ch        : out unsigned(1 downto 0); -- 0..3
        out_row       : out unsigned(3 downto 0); -- 0..9
        out_col       : out unsigned(3 downto 0); -- 0..9

        k_row         : out unsigned(1 downto 0); -- 0..2
        k_col         : out unsigned(1 downto 0); -- 0..2

        mul_start     : out std_logic;
        acc_load_bias : out std_logic;
        en_acc        : out std_logic;
        en_out_reg    : out std_logic;

        done          : out std_logic
    );
end entity layer1_conv1_fsm;

architecture behavioral of layer1_conv1_fsm is

    type state_t is (
        S_IDLE,
        S_INIT_OUT,
        S_K00_START, S_K00_WAIT,
        S_K01_START, S_K01_WAIT,
        S_K02_START, S_K02_WAIT,
        S_K10_START, S_K10_WAIT,
        S_K11_START, S_K11_WAIT,
        S_K12_START, S_K12_WAIT,
        S_K20_START, S_K20_WAIT,
        S_K21_START, S_K21_WAIT,
        S_K22_START, S_K22_WAIT,
        S_WRITE_OUT,
        S_DONE
    );

    signal state     : state_t;
    signal r_out_ch  : unsigned(1 downto 0);
    signal r_out_row : unsigned(3 downto 0);
    signal r_out_col : unsigned(3 downto 0);

    signal s_k_row   : unsigned(1 downto 0);
    signal s_k_col   : unsigned(1 downto 0);

begin

    out_ch  <= r_out_ch;
    out_row <= r_out_row;
    out_col <= r_out_col;
    k_row   <= s_k_row;
    k_col   <= s_k_col;

    -- for swithing between multiplication, adder and read and writing input/output
    seq_proc : process(clk, rst_n)
    begin
        if rst_n = '0' then
            state     <= S_IDLE;
            r_out_ch  <= (others => '0');
            r_out_row <= (others => '0');
            r_out_col <= (others => '0');
        elsif rising_edge(clk) then
            case state is
                when S_IDLE =>
                    r_out_ch  <= (others => '0');
                    r_out_row <= (others => '0');
                    r_out_col <= (others => '0');
                    if start = '1' then
                        state <= S_INIT_OUT;
                    end if;

                when S_INIT_OUT  => state <= S_K00_START;

                when S_K00_START => state <= S_K00_WAIT;
                when S_K00_WAIT  => if mul_done = '1' then state <= S_K01_START; end if;

                when S_K01_START => state <= S_K01_WAIT;
                when S_K01_WAIT  => if mul_done = '1' then state <= S_K02_START; end if;

                when S_K02_START => state <= S_K02_WAIT;
                when S_K02_WAIT  => if mul_done = '1' then state <= S_K10_START; end if;

                when S_K10_START => state <= S_K10_WAIT;
                when S_K10_WAIT  => if mul_done = '1' then state <= S_K11_START; end if;

                when S_K11_START => state <= S_K11_WAIT;
                when S_K11_WAIT  => if mul_done = '1' then state <= S_K12_START; end if;

                when S_K12_START => state <= S_K12_WAIT;
                when S_K12_WAIT  => if mul_done = '1' then state <= S_K20_START; end if;

                when S_K20_START => state <= S_K20_WAIT;
                when S_K20_WAIT  => if mul_done = '1' then state <= S_K21_START; end if;

                when S_K21_START => state <= S_K21_WAIT;
                when S_K21_WAIT  => if mul_done = '1' then state <= S_K22_START; end if;

                when S_K22_START => state <= S_K22_WAIT;
                when S_K22_WAIT  => if mul_done = '1' then state <= S_WRITE_OUT; end if;

                when S_WRITE_OUT =>
                    if r_out_ch = 3 and r_out_row = 9 and r_out_col = 9 then
                        state <= S_DONE;
                    else
                        if r_out_col = 9 then
                            r_out_col <= (others => '0');
                            if r_out_row = 9 then
                                r_out_row <= (others => '0');
                                r_out_ch  <= r_out_ch + 1;
                            else
                                r_out_row <= r_out_row + 1;
                            end if;
                        else
                            r_out_col <= r_out_col + 1;
                        end if;
                        state <= S_INIT_OUT;
                    end if;

                when S_DONE =>
                    if start = '0' then
                        state <= S_IDLE;
                    end if;

                when others =>
                    state <= S_IDLE;
            end case;
        end if;
    end process seq_proc;

    -- tapping kernels
    comb_proc : process(state, mul_done)
    begin
        en_param      <= '0';
        mul_start     <= '0';
        acc_load_bias <= '0';
        en_acc        <= '0';
        en_out_reg    <= '0';
        done          <= '0';
        s_k_row       <= "00";
        s_k_col       <= "00";

        case state is
            when S_IDLE =>
                en_param <= '1';

            when S_INIT_OUT =>
                acc_load_bias <= '1';
                en_acc        <= '1';

            when S_K00_START => s_k_row <= "00"; s_k_col <= "00"; mul_start <= '1';
            when S_K00_WAIT  => s_k_row <= "00"; s_k_col <= "00"; en_acc <= mul_done;

            when S_K01_START => s_k_row <= "00"; s_k_col <= "01"; mul_start <= '1';
            when S_K01_WAIT  => s_k_row <= "00"; s_k_col <= "01"; en_acc <= mul_done;

            when S_K02_START => s_k_row <= "00"; s_k_col <= "10"; mul_start <= '1';
            when S_K02_WAIT  => s_k_row <= "00"; s_k_col <= "10"; en_acc <= mul_done;

            when S_K10_START => s_k_row <= "01"; s_k_col <= "00"; mul_start <= '1';
            when S_K10_WAIT  => s_k_row <= "01"; s_k_col <= "00"; en_acc <= mul_done;

            when S_K11_START => s_k_row <= "01"; s_k_col <= "01"; mul_start <= '1';
            when S_K11_WAIT  => s_k_row <= "01"; s_k_col <= "01"; en_acc <= mul_done;

            when S_K12_START => s_k_row <= "01"; s_k_col <= "10"; mul_start <= '1';
            when S_K12_WAIT  => s_k_row <= "01"; s_k_col <= "10"; en_acc <= mul_done;

            when S_K20_START => s_k_row <= "10"; s_k_col <= "00"; mul_start <= '1';
            when S_K20_WAIT  => s_k_row <= "10"; s_k_col <= "00"; en_acc <= mul_done;

            when S_K21_START => s_k_row <= "10"; s_k_col <= "01"; mul_start <= '1';
            when S_K21_WAIT  => s_k_row <= "10"; s_k_col <= "01"; en_acc <= mul_done;

            when S_K22_START => s_k_row <= "10"; s_k_col <= "10"; mul_start <= '1';
            when S_K22_WAIT  => s_k_row <= "10"; s_k_col <= "10"; en_acc <= mul_done;

            when S_WRITE_OUT =>
                en_out_reg <= '1';

            when S_DONE =>
                done <= '1';

            when others =>
                null;
        end case;
    end process comb_proc;

    -- padding
    pad_proc : process(r_out_row, r_out_col, s_k_row, s_k_col)
        variable pad_r : std_logic;
        variable pad_c : std_logic;
    begin
        -- row offset
        if s_k_row = "00" then
            if r_out_row = "0000" then
                pad_r  := '1';
                in_row <= "0000";
            else
                pad_r  := '0';
                in_row <= r_out_row - 1;
            end if;
        elsif s_k_row = "01" then
            pad_r  := '0';
            in_row <= r_out_row;
        else
            if r_out_row = "1001" then
                pad_r  := '1';
                in_row <= "0000";
            else
                pad_r  := '0';
                in_row <= r_out_row + 1;
            end if;
        end if;

        -- column offset
        if s_k_col = "00" then
            if r_out_col = "0000" then
                pad_c  := '1';
                in_col <= "0000";
            else
                pad_c  := '0';
                in_col <= r_out_col - 1;
            end if;
        elsif s_k_col = "01" then
            pad_c  := '0';
            in_col <= r_out_col;
        else
            if r_out_col = "1001" then
                pad_c  := '1';
                in_col <= "0000";
            else
                pad_c  := '0';
                in_col <= r_out_col + 1;
            end if;
        end if;

        in_pad_zero <= pad_r or pad_c;
    end process pad_proc;

end architecture behavioral;