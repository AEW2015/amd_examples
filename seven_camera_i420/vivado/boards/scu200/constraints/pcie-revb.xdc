# Board connector P1. The endpoint GT XDC fixes X0Y0 through X0Y3.
set_property PACKAGE_PIN AC6 [get_ports pcie_refclk_clk_p]
set_property PACKAGE_PIN AC5 [get_ports pcie_refclk_clk_n]
set_property PACKAGE_PIN D20 [get_ports pcie_perst_n]
set_property IOSTANDARD LVCMOS18 [get_ports pcie_perst_n]
set_property PULLUP TRUE [get_ports pcie_perst_n]
create_clock -name sys_clk -period 10.000 [get_ports pcie_refclk_clk_p]

foreach {port ball} {
    pcie_link_rxp[0] AE2 pcie_link_rxn[0] AE1 pcie_link_txp[0] AF4 pcie_link_txn[0] AF3
    pcie_link_rxp[1] AG2 pcie_link_rxn[1] AG1 pcie_link_txp[1] AH4 pcie_link_txn[1] AH3
    pcie_link_rxp[2] AJ2 pcie_link_rxn[2] AJ1 pcie_link_txp[2] AK4 pcie_link_txn[2] AK3
    pcie_link_rxp[3] AL2 pcie_link_rxn[3] AL1 pcie_link_txp[3] AM4 pcie_link_txn[3] AM3
} {
    set_property PACKAGE_PIN $ball [get_ports $port]
}
