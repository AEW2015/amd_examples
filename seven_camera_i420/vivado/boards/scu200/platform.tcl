# SCU200-P board preset peripherals and local memory, embedded in this BD.
proc create_hier_cell_microblaze_riscv_0_local_memory { parentCell nameHier } {

  variable script_folder

  if { $parentCell eq "" || $nameHier eq "" } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2092 -severity "ERROR" "create_hier_cell_microblaze_riscv_0_local_memory() - Empty argument(s)!"}
     return
  }

  # Get object for parentCell
  set parentObj [get_bd_cells $parentCell]
  if { $parentObj == "" } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2090 -severity "ERROR" "Unable to find parent cell <$parentCell>!"}
     return
  }

  # Make sure parentObj is hier blk
  set parentType [get_property TYPE $parentObj]
  if { $parentType ne "hier" } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2091 -severity "ERROR" "Parent <$parentObj> has TYPE = <$parentType>. Expected to be <hier>."}
     return
  }

  # Save current instance; Restore later
  set oldCurInst [current_bd_instance .]

  # Set parent object as current
  current_bd_instance $parentObj

  # Create cell and set as current instance
  set hier_obj [create_bd_cell -type hier $nameHier]
  current_bd_instance $hier_obj

  # Create interface pins
  create_bd_intf_pin -mode MirroredMaster -vlnv xilinx.com:interface:lmb_rtl:1.0 DLMB

  create_bd_intf_pin -mode MirroredMaster -vlnv xilinx.com:interface:lmb_rtl:1.0 ILMB


  # Create pins
  create_bd_pin -dir I -type clk LMB_Clk
  create_bd_pin -dir I -type rst SYS_Rst

  # Create instance: dlmb_v10, and set properties
  set dlmb_v10 [ create_bd_cell -type ip -vlnv xilinx.com:ip:lmb_v10:3.0 dlmb_v10 ]

  # Create instance: ilmb_v10, and set properties
  set ilmb_v10 [ create_bd_cell -type ip -vlnv xilinx.com:ip:lmb_v10:3.0 ilmb_v10 ]

  # Create instance: dlmb_bram_if_cntlr, and set properties
  set dlmb_bram_if_cntlr [ create_bd_cell -type ip -vlnv xilinx.com:ip:lmb_bram_if_cntlr:4.0 dlmb_bram_if_cntlr ]
  set_property CONFIG.C_ECC {0} $dlmb_bram_if_cntlr


  # Create instance: ilmb_bram_if_cntlr, and set properties
  set ilmb_bram_if_cntlr [ create_bd_cell -type ip -vlnv xilinx.com:ip:lmb_bram_if_cntlr:4.0 ilmb_bram_if_cntlr ]
  set_property CONFIG.C_ECC {0} $ilmb_bram_if_cntlr


  # Create instance: lmb_bram, and set properties
  set lmb_bram [ create_bd_cell -type ip -vlnv xilinx.com:ip:blk_mem_gen:8.4 lmb_bram ]
  set_property -dict [list \
    CONFIG.Memory_Type {True_Dual_Port_RAM} \
    CONFIG.use_bram_block {BRAM_Controller} \
  ] $lmb_bram


  # Create interface connections
  connect_bd_intf_net -intf_net Conn [get_bd_intf_pins dlmb_v10/LMB_M] [get_bd_intf_pins DLMB]
  connect_bd_intf_net -intf_net Conn1 [get_bd_intf_pins dlmb_v10/LMB_Sl_0] [get_bd_intf_pins dlmb_bram_if_cntlr/SLMB]
  connect_bd_intf_net -intf_net Conn2 [get_bd_intf_pins ilmb_v10/LMB_M] [get_bd_intf_pins ILMB]
  connect_bd_intf_net -intf_net Conn3 [get_bd_intf_pins ilmb_v10/LMB_Sl_0] [get_bd_intf_pins ilmb_bram_if_cntlr/SLMB]
  connect_bd_intf_net -intf_net dlmb_bram_if_cntlr_BRAM_PORT [get_bd_intf_pins dlmb_bram_if_cntlr/BRAM_PORT] [get_bd_intf_pins lmb_bram/BRAM_PORTA]
  connect_bd_intf_net -intf_net ilmb_bram_if_cntlr_BRAM_PORT [get_bd_intf_pins ilmb_bram_if_cntlr/BRAM_PORT] [get_bd_intf_pins lmb_bram/BRAM_PORTB]

  # Create port connections
  connect_bd_net -net LMB_Clk_1  [get_bd_pins LMB_Clk] \
  [get_bd_pins dlmb_v10/LMB_Clk] \
  [get_bd_pins dlmb_bram_if_cntlr/LMB_Clk] \
  [get_bd_pins ilmb_v10/LMB_Clk] \
  [get_bd_pins ilmb_bram_if_cntlr/LMB_Clk]
  connect_bd_net -net SYS_Rst_1  [get_bd_pins SYS_Rst] \
  [get_bd_pins dlmb_v10/SYS_Rst] \
  [get_bd_pins dlmb_bram_if_cntlr/LMB_Rst] \
  [get_bd_pins ilmb_v10/SYS_Rst] \
  [get_bd_pins ilmb_bram_if_cntlr/LMB_Rst]

  # Restore current instance
  current_bd_instance $oldCurInst
}



  set lpddr5_sdram_4g [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:lpddr5_rtl:1.0 lpddr5_sdram_4g ]

  set default_sysclk1_lpddrmc [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_clock_rtl:1.0 default_sysclk1_lpddrmc ]
  set_property -dict [ list \
   CONFIG.FREQ_HZ {266670000} \
   ] $default_sysclk1_lpddrmc

  set dip_switches_8bits [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:gpio_rtl:1.0 dip_switches_8bits ]

  set led_8bits [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:gpio_rtl:1.0 led_8bits ]

  set push_buttons_5bits [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:gpio_rtl:1.0 push_buttons_5bits ]

  set iic [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:iic_rtl:1.0 iic ]

  set uartb [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:uart_rtl:1.0 uartb ]

  set uartc [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:uart_rtl:1.0 uartc ]

  set uart0 [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:uart_rtl:1.0 uart0 ]


  set pcie_refclk [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_clock_rtl:1.0 pcie_refclk ]
  set_property -dict [ list \
   CONFIG.FREQ_HZ {100000000} \
   ] $pcie_refclk

  set pcie_link [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:pcie_7x_mgt_rtl:1.0 pcie_link ]


  set resetn [ create_bd_port -dir I -type rst resetn ]
  set_property -dict [ list \
   CONFIG.POLARITY {ACTIVE_LOW} \
 ] $resetn

  set dvp_pclk [ create_bd_port -dir I dvp_pclk ]
  set dvp_href [ create_bd_port -dir I dvp_href ]
  set dvp_vsync [ create_bd_port -dir I dvp_vsync ]
  set dvp_data [ create_bd_port -dir I -from 7 -to 0 dvp_data ]
  set camera_power [ create_bd_port -dir O camera_power ]
  set camera_aux [ create_bd_port -dir O camera_aux ]
  set camera_sda [ create_bd_port -dir IO camera_sda ]
  set camera_scl [ create_bd_port -dir IO camera_scl ]
  set camera_power2 [ create_bd_port -dir O camera_power2 ]
  set camera_aux2 [ create_bd_port -dir O camera_aux2 ]
  set camera_sda2 [ create_bd_port -dir IO camera_sda2 ]
  set camera_scl2 [ create_bd_port -dir IO camera_scl2 ]
  set dvp_reset_n [ create_bd_port -dir O dvp_reset_n ]
  set dvp_pwdn [ create_bd_port -dir O dvp_pwdn ]
  set dvp_xclk [ create_bd_port -dir O dvp_xclk ]
  set dvp_sda [ create_bd_port -dir IO dvp_sda ]
  set dvp_scl [ create_bd_port -dir IO dvp_scl ]
  set pcie_perst_n [ create_bd_port -dir I -type rst pcie_perst_n ]
  set_property -dict [ list \
   CONFIG.POLARITY {ACTIVE_LOW} \
 ] $pcie_perst_n

create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_clock_rtl:1.0 sys_diff_clock
set_property CONFIG.FREQ_HZ 200000000 [get_bd_intf_ports sys_diff_clock]
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_timer:2.0 axi_timer_0
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_iic:2.1 axi_iic_0
set_property -dict {
    CONFIG.IIC_BOARD_INTERFACE {iic}
    CONFIG.USE_BOARD_FLOW {true}
} [get_bd_cells axi_iic_0]
create_bd_cell -type ip -vlnv xilinx.com:ip:microblaze_riscv:1.0 microblaze_riscv_0
set_property -dict {
    CONFIG.C_DEBUG_ENABLED {1}
    CONFIG.C_D_AXI {1}
    CONFIG.C_D_LMB {1}
    CONFIG.C_I_LMB {1}
    CONFIG.G_TEMPLATE_LIST {2}
} [get_bd_cells microblaze_riscv_0]
create_hier_cell_microblaze_riscv_0_local_memory [current_bd_instance .] microblaze_riscv_0_local_memory
create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 microblaze_riscv_0_axi_periph
set_property -dict {
    CONFIG.NUM_MI {9}
    CONFIG.NUM_SI {1}
} [get_bd_cells microblaze_riscv_0_axi_periph]
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_intc:4.1 microblaze_riscv_0_axi_intc
set_property -dict {
    CONFIG.C_HAS_FAST {0}
} [get_bd_cells microblaze_riscv_0_axi_intc]
create_bd_cell -type ip -vlnv xilinx.com:ip:mdm_riscv:1.0 mdm_1
create_bd_cell -type inline_hdl -vlnv xilinx.com:inline_hdl:ilconcat:1.0 microblaze_riscv_0_ilconcat
set_property -dict {
    CONFIG.NUM_PORTS {5}
} [get_bd_cells microblaze_riscv_0_ilconcat]
create_bd_cell -type ip -vlnv xilinx.com:ip:clk_wiz:6.0 clk_wiz_1
set_property -dict {
    CONFIG.CLKOUT2_REQUESTED_OUT_FREQ {200}
    CONFIG.CLKOUT2_USED {true}
    CONFIG.CLK_IN1_BOARD_INTERFACE {Custom}
    CONFIG.PRIM_IN_FREQ {200.000}
    CONFIG.PRIM_SOURCE {Differential_clock_capable_pin}
    CONFIG.RESET_BOARD_INTERFACE {resetn}
    CONFIG.USE_BOARD_FLOW {false}
} [get_bd_cells clk_wiz_1]
create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 rst_clk_wiz_1_100M
set_property -dict {
    CONFIG.RESET_BOARD_INTERFACE {resetn}
    CONFIG.USE_BOARD_FLOW {true}
} [get_bd_cells rst_clk_wiz_1_100M]
create_bd_cell -type ip -vlnv xilinx.com:ip:lpddrmc:1.0 lpddrmc_0
set_property -dict {
    CONFIG.LPDDR5_BOARD_INTERFACE {lpddr5_sdram_4g}
    CONFIG.LPDDR_ADDRESS_BLOCK_BASEADDR {0x00080000000}
    CONFIG.SYSCLK_BOARD_INTERFACE {default_sysclk1_lpddrmc}
    CONFIG.USER_XSDB_INTF_EN {TRUE}
} [get_bd_cells lpddrmc_0]
create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 axi_smc
set_property -dict {
    CONFIG.NUM_CLKS {2}
    CONFIG.NUM_MI {2}
    CONFIG.NUM_SI {6}
} [get_bd_cells axi_smc]
create_bd_cell -type ip -vlnv xilinx.com:ip:pmcbridge:1.0 pmcbridge_0
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:2.0 axi_gpio_0
set_property -dict {
    CONFIG.GPIO2_BOARD_INTERFACE {led_8bits}
    CONFIG.GPIO_BOARD_INTERFACE {dip_switches_8bits}
    CONFIG.USE_BOARD_FLOW {true}
} [get_bd_cells axi_gpio_0]
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:2.0 axi_gpio_1
set_property -dict {
    CONFIG.GPIO_BOARD_INTERFACE {push_buttons_5bits}
    CONFIG.USE_BOARD_FLOW {true}
} [get_bd_cells axi_gpio_1]
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_uartlite:2.0 axi_uartlite_0
set_property -dict {
    CONFIG.C_BAUDRATE {115200}
    CONFIG.UARTLITE_BOARD_INTERFACE {uartb}
    CONFIG.USE_BOARD_FLOW {true}
} [get_bd_cells axi_uartlite_0]
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_uartlite:2.0 axi_uartlite_1
set_property -dict {
    CONFIG.C_BAUDRATE {115200}
    CONFIG.UARTLITE_BOARD_INTERFACE {uartc}
    CONFIG.USE_BOARD_FLOW {true}
} [get_bd_cells axi_uartlite_1]
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_uartlite:2.0 axi_uartlite_2
set_property -dict {
    CONFIG.C_BAUDRATE {115200}
    CONFIG.UARTLITE_BOARD_INTERFACE {uart0}
    CONFIG.USE_BOARD_FLOW {true}
} [get_bd_cells axi_uartlite_2]
create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 rst_video
create_bd_cell -type ip -vlnv xilinx.com:ip:pcie4ce_uscale_plus:1.0 USB4_PCIe_Gen3_x4
set_property -dict {
    CONFIG.AXISTEN_IF_RC_STRADDLE {true}
    CONFIG.PF0_DEVICE_ID {D004}
    CONFIG.PF0_DEV_CAP_FUNCTION_LEVEL_RESET_CAPABLE {true}
    CONFIG.PL_DISABLE_LANE_REVERSAL {true}
    CONFIG.PL_LINK_CAP_MAX_LINK_SPEED {8.0_GT/s}
    CONFIG.PL_LINK_CAP_MAX_LINK_WIDTH {X4}
    CONFIG.REF_CLK_FREQ {100_MHz}
    CONFIG.axisten_freq {125}
    CONFIG.axisten_if_enable_client_tag {true}
    CONFIG.axisten_if_width {256_bit}
    CONFIG.en_gt_selection {true}
    CONFIG.enable_jtag_dbg {false}
    CONFIG.mode_selection {Advanced}
    CONFIG.select_quad {GTH_Quad_221}
    CONFIG.sys_reset_polarity {ACTIVE_LOW}
    CONFIG.vendor_id {10EE}
} [get_bd_cells USB4_PCIe_Gen3_x4]
create_bd_cell -type ip -vlnv xilinx.com:ip:vio:3.0 camera_j31
set_property -dict {
    CONFIG.C_NUM_PROBE_IN {1}
    CONFIG.C_NUM_PROBE_OUT {1}
    CONFIG.C_PROBE_IN0_WIDTH {16}
    CONFIG.C_PROBE_OUT0_INIT_VAL {00000000}
    CONFIG.C_PROBE_OUT0_WIDTH {8}
} [get_bd_cells camera_j31]
create_bd_cell -type ip -vlnv xilinx.com:ip:vio:3.0 camera_j26
set_property -dict {
    CONFIG.C_NUM_PROBE_IN {1}
    CONFIG.C_NUM_PROBE_OUT {1}
    CONFIG.C_PROBE_IN0_WIDTH {16}
    CONFIG.C_PROBE_OUT0_INIT_VAL {00000000}
    CONFIG.C_PROBE_OUT0_WIDTH {8}
} [get_bd_cells camera_j26]
create_bd_cell -type ip -vlnv xilinx.com:ip:vio:3.0 camera_dvp
set_property -dict {
    CONFIG.C_NUM_PROBE_IN {1}
    CONFIG.C_NUM_PROBE_OUT {1}
    CONFIG.C_PROBE_IN0_WIDTH {16}
    CONFIG.C_PROBE_OUT0_INIT_VAL {00000000}
    CONFIG.C_PROBE_OUT0_WIDTH {8}
} [get_bd_cells camera_dvp]
create_bd_cell -type ip -vlnv xilinx.com:ip:vio:3.0 mipi_bank_control
set_property -dict {
    CONFIG.C_NUM_PROBE_IN {1}
    CONFIG.C_NUM_PROBE_OUT {1}
    CONFIG.C_PROBE_IN0_WIDTH {1}
    CONFIG.C_PROBE_OUT0_INIT_VAL {0}
    CONFIG.C_PROBE_OUT0_WIDTH {1}
} [get_bd_cells mipi_bank_control]
create_bd_cell -type ip -vlnv xilinx.com:ip:vio:3.0 ov5640_ingress_status
set_property -dict {
    CONFIG.C_NUM_PROBE_IN {1}
    CONFIG.C_NUM_PROBE_OUT {0}
    CONFIG.C_PROBE_IN0_WIDTH {8}
} [get_bd_cells ov5640_ingress_status]

# Peripherals, memory ports and on-board clocks
bus USB4_PCIe_Gen3_x4/pcie4_mgt pcie_link
bus dip_switches_8bits axi_gpio_0/GPIO
bus led_8bits axi_gpio_0/GPIO2
bus push_buttons_5bits axi_gpio_1/GPIO
bus iic axi_iic_0/IIC
bus axi_smc/M00_AXI lpddrmc_0/S0_AXI
bus axi_smc/M01_AXI lpddrmc_0/S1_AXI
bus uartb axi_uartlite_0/UART
bus uartc axi_uartlite_1/UART
bus uart0 axi_uartlite_2/UART
bus default_sysclk1_lpddrmc lpddrmc_0/SYS_CLK
bus lpddr5_sdram_4g lpddrmc_0/LPDDR5
bus mdm_1/MBDEBUG_0 microblaze_riscv_0/DEBUG
bus microblaze_riscv_0/DLMB microblaze_riscv_0_local_memory/DLMB
bus microblaze_riscv_0/ILMB microblaze_riscv_0_local_memory/ILMB
bus microblaze_riscv_0/M_AXI_DC axi_smc/S00_AXI
bus microblaze_riscv_0_axi_periph/S00_AXI microblaze_riscv_0/M_AXI_DP
bus microblaze_riscv_0/M_AXI_IC axi_smc/S01_AXI
bus microblaze_riscv_0_axi_intc/interrupt microblaze_riscv_0/INTERRUPT
bus microblaze_riscv_0_axi_periph/M00_AXI microblaze_riscv_0_axi_intc/s_axi
bus microblaze_riscv_0_axi_periph/M01_AXI pmcbridge_0/S_AXI
bus microblaze_riscv_0_axi_periph/M02_AXI axi_iic_0/S_AXI
bus microblaze_riscv_0_axi_periph/M03_AXI axi_timer_0/S_AXI
bus microblaze_riscv_0_axi_periph/M04_AXI axi_gpio_0/S_AXI
bus microblaze_riscv_0_axi_periph/M05_AXI axi_gpio_1/S_AXI
bus microblaze_riscv_0_axi_periph/M06_AXI axi_uartlite_0/S_AXI
bus microblaze_riscv_0_axi_periph/M07_AXI axi_uartlite_1/S_AXI
bus microblaze_riscv_0_axi_periph/M08_AXI axi_uartlite_2/S_AXI
link_pins axi_iic_0/iic2intc_irpt microblaze_riscv_0_ilconcat/In1
link_pins axi_timer_0/interrupt microblaze_riscv_0_ilconcat/In0
link_pins axi_uartlite_0/interrupt microblaze_riscv_0_ilconcat/In2
link_pins axi_uartlite_1/interrupt microblaze_riscv_0_ilconcat/In3
link_pins axi_uartlite_2/interrupt microblaze_riscv_0_ilconcat/In4
link_pins clk_wiz_1/clk_out2 camera_j31/clk camera_j26/clk camera_dvp/clk
link_pins clk_wiz_1/locked rst_clk_wiz_1_100M/dcm_locked rst_video/dcm_locked
link_pins mdm_1/Debug_SYS_Rst rst_clk_wiz_1_100M/mb_debug_sys_rst
link_pins clk_wiz_1/clk_out1 rst_clk_wiz_1_100M/slowest_sync_clk microblaze_riscv_0/Clk microblaze_riscv_0_axi_periph/aclk microblaze_riscv_0_axi_intc/s_axi_aclk microblaze_riscv_0_local_memory/LMB_Clk axi_smc/aclk lpddrmc_0/aclk0 lpddrmc_0/aclk1 lpddrmc_0/dbg_apb_clk pmcbridge_0/S_AXI_clk axi_iic_0/s_axi_aclk axi_timer_0/s_axi_aclk axi_gpio_0/s_axi_aclk axi_gpio_1/s_axi_aclk axi_uartlite_0/s_axi_aclk axi_uartlite_1/s_axi_aclk axi_uartlite_2/s_axi_aclk mipi_bank_control/clk ov5640_ingress_status/clk
link_pins microblaze_riscv_0_ilconcat/dout microblaze_riscv_0_axi_intc/intr
link_pins USB4_PCIe_Gen3_x4/user_clk axi_smc/aclk1 rst_video/slowest_sync_clk
link_pins resetn clk_wiz_1/resetn rst_clk_wiz_1_100M/ext_reset_in rst_video/ext_reset_in
link_pins rst_clk_wiz_1_100M/bus_struct_reset microblaze_riscv_0_local_memory/SYS_Rst
link_pins rst_clk_wiz_1_100M/interconnect_aresetn lpddrmc_0/apb_rst_n
link_pins rst_clk_wiz_1_100M/mb_reset microblaze_riscv_0/Reset
link_pins rst_clk_wiz_1_100M/peripheral_aresetn microblaze_riscv_0_axi_periph/aresetn microblaze_riscv_0_axi_intc/s_axi_aresetn axi_smc/aresetn axi_iic_0/s_axi_aresetn axi_timer_0/s_axi_aresetn axi_gpio_0/s_axi_aresetn axi_gpio_1/s_axi_aresetn axi_uartlite_0/s_axi_aresetn axi_uartlite_1/s_axi_aresetn axi_uartlite_2/s_axi_aresetn
bus sys_diff_clock clk_wiz_1/CLK_IN1_D

# Keep the preset MicroBlaze V map, including both 1 GiB windows.
assign_bd_address -offset 0x40000000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs axi_gpio_0/S_AXI/Reg] -force
assign_bd_address -offset 0x40010000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs axi_gpio_1/S_AXI/Reg] -force
assign_bd_address -offset 0x40800000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs axi_iic_0/S_AXI/Reg] -force
assign_bd_address -offset 0x41C00000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs axi_timer_0/S_AXI/Reg] -force
assign_bd_address -offset 0x40600000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs axi_uartlite_0/S_AXI/Reg] -force
assign_bd_address -offset 0x40610000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs axi_uartlite_1/S_AXI/Reg] -force
assign_bd_address -offset 0x40620000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs axi_uartlite_2/S_AXI/Reg] -force
assign_bd_address -offset 0x00000000 -range 0x00020000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs microblaze_riscv_0_local_memory/dlmb_bram_if_cntlr/SLMB/Mem] -force
assign_bd_address -offset 0x80000000 -range 0x40000000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs lpddrmc_0/LPDDRMC_S0_AXI/LPDDRMC_ADDRESS_BLOCK] -force
assign_bd_address -offset 0xC0000000 -range 0x40000000 -with_name SEG_lpddrmc_0_LPDDRMC_ADDRESS_BLOCK_1 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs lpddrmc_0/LPDDRMC_S1_AXI/LPDDRMC_ADDRESS_BLOCK] -force
assign_bd_address -offset 0x41200000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs microblaze_riscv_0_axi_intc/S_AXI/Reg] -force
assign_bd_address -offset 0x04130000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/CCU_APB/ccu_apb_0] -force
assign_bd_address -offset 0x04060000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/CCU_RD_STREAM/ccu_rd_stream_0] -force
assign_bd_address -offset 0x04070000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/CCU_WR_STREAM/ccu_wr_stream_0] -force
assign_bd_address -offset 0x04028000 -range 0x00008000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/PLM_CONFIG/plm_config_0] -force
assign_bd_address -offset 0x040F0000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/PMC_AES/pmcl_aes_0] -force
assign_bd_address -offset 0x040E0000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/PMCL_DMA/pmcl_dma_0] -force
assign_bd_address -offset 0x04140000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/PMCL_ECDSA_RSA/pmcl_ecdsa_rsa_0] -force
assign_bd_address -offset 0x04160000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/PMCL_EFUSE/pmcl_efuse_0] -force
assign_bd_address -offset 0x040A0000 -range 0x00020000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/PMCL_GLOBAL/pmcl_global_0] -force
assign_bd_address -offset 0x04090000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/PMCL_OSPI/pmcl_ospi_0] -force
assign_bd_address -offset 0x04080000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/PMCL_PUF/pmcl_puf_0] -force
assign_bd_address -offset 0x04100000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/PMCL_SHA3/pmcl_sha3_0] -force
assign_bd_address -offset 0x04110000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/PMCL_SLAVE_BOOT/pmcl_slave_boot_0] -force
assign_bd_address -offset 0x040C0000 -range 0x00020000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/PMCL_TAP/pmcl_tap_0] -force
assign_bd_address -offset 0x04120000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/PMCL_TRNG/pmcl_trng_0] -force
assign_bd_address -offset 0x04040000 -range 0x00001000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/RV_IOMODULE/rv_iomodule_0] -force
assign_bd_address -offset 0x04042000 -range 0x00001000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/RV_RAM_DATA_ECC_CTRL/rv_ram_data_ecc_ctrl_0] -force
assign_bd_address -offset 0x04041000 -range 0x00001000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/RV_RAM_INSTR_ECC_CTRL/rv_ram_instr_ecc_ctrl_0] -force
assign_bd_address -offset 0x04050000 -range 0x00010000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Data] [get_bd_addr_segs pmcbridge_0/SLAVE_BOOT_STREAM/slave_boot_stream_0] -force
assign_bd_address -offset 0x00000000 -range 0x00020000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Instruction] [get_bd_addr_segs microblaze_riscv_0_local_memory/ilmb_bram_if_cntlr/SLMB/Mem] -force
assign_bd_address -offset 0x80000000 -range 0x40000000 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Instruction] [get_bd_addr_segs lpddrmc_0/LPDDRMC_S0_AXI/LPDDRMC_ADDRESS_BLOCK] -force
assign_bd_address -offset 0xC0000000 -range 0x40000000 -with_name SEG_lpddrmc_0_LPDDRMC_ADDRESS_BLOCK_1 -target_address_space [get_bd_addr_spaces microblaze_riscv_0/Instruction] [get_bd_addr_segs lpddrmc_0/LPDDRMC_S1_AXI/LPDDRMC_ADDRESS_BLOCK] -force
