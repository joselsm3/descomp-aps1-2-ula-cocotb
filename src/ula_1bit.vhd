library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------
entity ula_1bit is
port(
    a, b, cin : in  std_logic;
    control   : in  std_logic_vector(2 downto 0);
    outi, cout: out std_logic
);
end ula_1bit;

-------------------------------------------------

architecture behv1 of ula_1bit is

component fa is
port(
    a, b, cin : in  std_logic;
    s, cout   : out std_logic
);
end component;

component logicUnit is
port(
    a, b : in  std_logic;
    s    : in  std_logic_vector(1 downto 0);
    y    : out std_logic
);
end component;

signal b_in                            : std_logic;
signal full_adder_out, logic_unit_out  : std_logic;
begin

    -- control(0) = '1' inverte B para realizar a subtracao
    b_in <= b xor control(0);

    FULL_ADDER: fa
    port map(
        a    => a,
        b    => b_in,
        cin  => cin,
        s    => full_adder_out,
        cout => cout
    );

    LOGIC_UNIT: logicUnit
    port map(
        a => a,
        b => b,
        s => control(1 downto 0),
        y => logic_unit_out
    );

    -- control(2) seleciona entre a unidade aritmetica e a logica
    outi <= full_adder_out when control(2) = '0' else
            logic_unit_out;

end behv1;
