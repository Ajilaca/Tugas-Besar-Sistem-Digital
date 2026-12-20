-- Tipe data bersama untuk bagian 9-11 (FC layer, argmax, softmax).
library ieee;
use ieee.std_logic_1164.all;

package head_types_pkg is
    subtype gap_t is std_logic_vector(13 downto 0);
    type gap_vec_t is array (0 to 15) of gap_t;

    constant LOGIT_W : integer := 24;
    subtype logit_t is std_logic_vector(LOGIT_W - 1 downto 0);
    type logit_vec_t is array (0 to 9) of logit_t;
end package head_types_pkg;
