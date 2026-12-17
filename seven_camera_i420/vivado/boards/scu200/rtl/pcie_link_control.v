`timescale 1ns/1ps
// Manage PCIe bus mastering and acknowledge function resets after DMA drains.
module pcie_link_control (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 pcie_clk CLK",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME pcie_clk, ASSOCIATED_BUSIF PCIE_CONTROL:PCIE_STATUS, ASSOCIATED_RESET user_reset, FREQ_HZ 125000000" *)
    input wire pcie_clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 user_reset RST",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME user_reset, POLARITY ACTIVE_HIGH" *)
    input wire user_reset,
    input wire link_up,
    input wire recovery_ack,
    output wire bme,
    output wire recovery_request,
    output wire requester_link_reset,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_control:1.0 PCIE_CONTROL flr_in_process" *)
    input wire [3:0] flr_in_process,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_control:1.0 PCIE_CONTROL flr_done" *)
    output wire [3:0] flr_done,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_control:1.0 PCIE_CONTROL vf_flr_in_process" *)
    input wire [251:0] vf_flr_in_process,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_control:1.0 PCIE_CONTROL vf_flr_done" *)
    output wire vf_flr_done,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_control:1.0 PCIE_CONTROL vf_flr_func_num" *)
    output wire [7:0] vf_flr_func_num,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_control:1.0 PCIE_CONTROL power_state_change_interrupt" *)
    input wire power_state_change_interrupt,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_control:1.0 PCIE_CONTROL power_state_change_ack" *)
    output wire power_state_change_ack,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_control:1.0 PCIE_CONTROL link_training_enable" *)
    output wire link_training_enable,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_control:1.0 PCIE_CONTROL config_space_enable" *)
    output wire config_space_enable,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_control:1.0 PCIE_CONTROL dsn" *)
    output wire [63:0] dsn,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_control:1.0 PCIE_CONTROL err_cor_in" *)
    output wire err_cor_in,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_control:1.0 PCIE_CONTROL err_uncor_in" *)
    output wire err_uncor_in,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_control:1.0 PCIE_CONTROL hot_reset_in" *)
    output wire hot_reset_in,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_control:1.0 PCIE_CONTROL req_pm_transition_l23_ready" *)
    output wire req_pm_transition_l23_ready,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_control:1.0 PCIE_CONTROL ds_port_number" *)
    output wire [7:0] ds_port_number,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_control:1.0 PCIE_CONTROL ds_bus_number" *)
    output wire [7:0] ds_bus_number,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_control:1.0 PCIE_CONTROL ds_device_number" *)
    output wire [4:0] ds_device_number,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_status:1.0 PCIE_STATUS function_status" *)
    input wire [15:0] function_status,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_status:1.0 PCIE_STATUS ltssm_state" *)
    input wire [5:0] ltssm_state,
    (* X_INTERFACE_INFO = "xilinx.com:display_pcie4:pcie4_cfg_status:1.0 PCIE_STATUS cq_np_req" *)
    output wire [1:0] cq_np_req
);
    assign bme = function_status[2];
    assign recovery_request = flr_in_process[0] || !link_up;
    assign requester_link_reset = user_reset;

    reg pf0_reported = 0;
    reg [1:0] pf1_request = 0, vf0_request = 0;
    reg [7:0] vf_function = 0;
    always @(posedge pcie_clk) begin
        if (user_reset || !flr_in_process[0])
            pf0_reported <= 0;
        else if (recovery_ack)
            pf0_reported <= 1;
        if (user_reset) begin
            pf1_request <= 0;
            vf0_request <= 0;
            vf_function <= 0;
        end else begin
            pf1_request <= {pf1_request[0], flr_in_process[1]};
            vf0_request <= {vf0_request[0], vf_flr_in_process[0]};
            vf_function <= vf_function + 1'b1;
        end
    end

    // PF0 acknowledges only after the transport has quiesced and drained.
    assign flr_done = {2'b00, pf1_request == 2'b01,
                       flr_in_process[0] && recovery_ack && !pf0_reported};
    assign vf_flr_done = vf0_request == 2'b01;
    assign vf_flr_func_num = vf_function;

    assign cq_np_req = 2'b01;
    assign power_state_change_ack = power_state_change_interrupt;
    assign config_space_enable = 1'b1;
    assign link_training_enable = 1'b1;
    assign dsn = 64'h0000000101000A35;
    assign {err_cor_in, err_uncor_in, hot_reset_in, req_pm_transition_l23_ready,
            ds_port_number, ds_bus_number, ds_device_number} = 0;
endmodule
