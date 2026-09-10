-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------

entity ULA is
  port (
    A             : in  std_logic_vector(31 downto 0);
    B             : in  std_logic_vector(31 downto 0);
    control       : in  std_logic_vector(2 downto 0);
    result        : out std_logic_vector(31 downto 0);
    flag_neg      : out std_logic;
    flag_zero     : out std_logic;
    flag_overflow : out std_logic
  );
end entity ULA;

-------------------------------------------------

architecture estrutural of ULA is

  component ula_32bits is
    port (
      a, b    : in  std_logic_vector(31 downto 0);
      control : in  std_logic_vector(2 downto 0);
      outi    : out std_logic_vector(31 downto 0);
      cout    : out std_logic;
      c_out30 : out std_logic
    );
  end component;

  component flags is
    port (
      c_out31       : in  std_logic;
      c_out30       : in  std_logic;
      ula_out       : in  std_logic_vector(31 downto 0);
      flag_neg      : out std_logic;
      flag_zero     : out std_logic;
      flag_overflow : out std_logic
    );
  end component;

  signal result_int : std_logic_vector(31 downto 0);
  signal cout31_int : std_logic;
  signal cout30_int : std_logic;

begin

  ULA32 : ula_32bits
    port map (
      a       => A,
      b       => B,
      control => control,
      outi    => result_int,
      cout    => cout31_int,
      c_out30 => cout30_int
    );

  FLAGS_IP : flags
    port map (
      c_out31       => cout31_int,
      c_out30       => cout30_int,
      ula_out       => result_int,
      flag_neg      => flag_neg,
      flag_zero     => flag_zero,
      flag_overflow => flag_overflow
    );

  result <= result_int;

end architecture estrutural;
