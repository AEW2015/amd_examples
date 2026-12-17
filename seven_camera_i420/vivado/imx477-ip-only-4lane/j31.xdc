# Shared 200 MHz system reference for the board clock wizard and camera.
set_property PACKAGE_PIN V28 [get_ports sys_diff_clock_clk_p]
set_property PACKAGE_PIN U28 [get_ports sys_diff_clock_clk_n]
set_property IOSTANDARD LVDS [get_ports {sys_diff_clock_clk_p sys_diff_clock_clk_n}]
# Clocking Wizard constrains this differential input at 200 MHz.
# SCU200 RevB1 MIPI 1 (J31), bank 45. D-PHY IP supplies the MIPI I/O mode.
set_property PACKAGE_PIN Y27 [get_ports J31_clk_p]
set_property PACKAGE_PIN Y28 [get_ports J31_clk_n]
set_property PACKAGE_PIN U26 [get_ports {J31_data_p[0]}]
set_property PACKAGE_PIN T26 [get_ports {J31_data_n[0]}]
set_property PACKAGE_PIN Y29 [get_ports {J31_data_p[1]}]
set_property PACKAGE_PIN Y30 [get_ports {J31_data_n[1]}]
set_property PACKAGE_PIN W26 [get_ports {J31_data_p[2]}]
set_property PACKAGE_PIN V26 [get_ports {J31_data_n[2]}]
set_property PACKAGE_PIN W30 [get_ports {J31_data_p[3]}]
set_property PACKAGE_PIN V30 [get_ports {J31_data_n[3]}]
# SCU200 J31 control. Default power and auxiliary outputs are both low.
set_property PACKAGE_PIN AJ28 [get_ports {sensor_pins[0]}]
set_property PACKAGE_PIN AK28 [get_ports {sensor_pins[1]}]
set_property PACKAGE_PIN AM29 [get_ports sensor_iic_sda_io]
set_property PACKAGE_PIN AM28 [get_ports sensor_iic_scl_io]
set_property IOSTANDARD LVCMOS33 [get_ports {sensor_pins[*] sensor_iic_sda_io sensor_iic_scl_io}]
