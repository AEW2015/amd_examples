# SCU200 Rev B4, J17 GMII and management pads.
set_property PACKAGE_PIN AM20 [get_ports mdio]
set_property PACKAGE_PIN AL17 [get_ports mdc]
set_property PACKAGE_PIN AK17 [get_ports phy_reset_n]
set_property PACKAGE_PIN AF15 [get_ports rx_clk]
set_property PACKAGE_PIN AK18 [get_ports {rx_data[0]}]
set_property PACKAGE_PIN AJ18 [get_ports {rx_data[1]}]
set_property PACKAGE_PIN AG21 [get_ports {rx_data[2]}]
set_property PACKAGE_PIN AG20 [get_ports {rx_data[3]}]
set_property PACKAGE_PIN AF16 [get_ports rx_dv]
set_property PACKAGE_PIN AH17 [get_ports rx_er]
set_property PULLUP TRUE [get_ports mdio]
set_property IOSTANDARD LVCMOS18 [get_ports {mdio mdc phy_reset_n rx_clk rx_data[*] rx_dv rx_er}]

# SCU200 Rev B4 sheets 29 and 31, upper byte lanes from U42.
set_property PACKAGE_PIN AJ19 [get_ports {rx_data[4]}]
set_property PACKAGE_PIN AH19 [get_ports {rx_data[5]}]
set_property PACKAGE_PIN AG17 [get_ports {rx_data[6]}]
set_property PACKAGE_PIN AF17 [get_ports {rx_data[7]}]
create_clock -name rxc -period 8.000 [get_ports rx_clk]
# DP83867 GMII clock-to-output delay plus 150 ps of board skew.
set_input_delay -clock [get_clocks rxc] -min 0.35 [get_ports {rx_data[*] rx_dv rx_er}]
set_input_delay -clock [get_clocks rxc] -max 5.65 [get_ports {rx_data[*] rx_dv rx_er}]
