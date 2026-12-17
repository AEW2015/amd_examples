`timescale 1ns/1ps

// J17 GMII plus local I420 records share one PCIe DMA ring.
module scu200_native_network_transport (
    input wire raw_valid, raw_last, raw_abort,
    input wire [255:0] raw_data,
    input wire [31:0] raw_frame_id,
    input wire [1:0] raw_camera,
    output wire raw_ready, raw_frame_done, raw_error, raw_transport_reset,
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 pcie_clk CLK",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME pcie_clk, ASSOCIATED_BUSIF CQ:RC:CC:RQ, ASSOCIATED_RESET pcie_reset, FREQ_HZ 125000000" *)
    input wire pcie_clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 pcie_reset RST",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME pcie_reset, POLARITY ACTIVE_HIGH" *)
    input wire pcie_reset,
    input wire bme, recovery_request, requester_link_reset,
    output wire recovery_ack,
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 network_init_clk CLK",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME network_init_clk, FREQ_HZ 100000000" *)
    input wire network_init_clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 rx_clk CLK",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME rx_clk, FREQ_HZ 125000000" *)
    input wire rx_clk,
    input wire [7:0] rx_data,
    input wire rx_dv, rx_er,
    output wire mdc, phy_reset_n,
    inout wire mdio,

    // Port A stores GMII records in 64-bit words. Port B serves 256-bit PCIe beats.
    (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 J17_WRITE CLK", X_INTERFACE_MODE = "master" *)
    output wire j17_write_clk,
    (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 J17_WRITE EN" *)
    output wire j17_write_en,
    (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 J17_WRITE WE" *)
    output wire [0:0] j17_write_we,
    (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 J17_WRITE ADDR" *)
    output wire [12:0] j17_write_addr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 J17_WRITE DIN" *)
    output wire [63:0] j17_write_data,
    (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 J17_READ CLK", X_INTERFACE_MODE = "master" *)
    output wire j17_read_clk,
    (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 J17_READ EN" *)
    output wire j17_read_en,
    (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 J17_READ ADDR" *)
    output wire [10:0] j17_read_addr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 J17_READ DOUT" *)
    input wire [255:0] j17_read_data,

    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 CQ TDATA" *)
    input wire [255:0] cq_data,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 CQ TKEEP" *)
    input wire [7:0] cq_keep,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 CQ TUSER" *)
    input wire [87:0] cq_user,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 CQ TLAST" *)
    input wire cq_last,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 CQ TVALID" *)
    input wire cq_valid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 CQ TREADY" *)
    output wire cq_ready,

    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 RC TDATA" *)
    input wire [255:0] rc_data,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 RC TKEEP" *)
    input wire [7:0] rc_keep,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 RC TUSER" *)
    input wire [74:0] rc_user,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 RC TLAST" *)
    input wire rc_last,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 RC TVALID" *)
    input wire rc_valid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 RC TREADY" *)
    output wire rc_ready,

    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 CC TDATA" *)
    output wire [255:0] cc_data,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 CC TKEEP" *)
    output wire [7:0] cc_keep,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 CC TUSER" *)
    output wire [32:0] cc_user,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 CC TLAST" *)
    output wire cc_last,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 CC TVALID" *)
    output wire cc_valid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 CC TREADY" *)
    input wire cc_ready,

    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 RQ TDATA" *)
    output wire [255:0] rq_data,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 RQ TKEEP" *)
    output wire [7:0] rq_keep,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 RQ TUSER" *)
    output wire [61:0] rq_user,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 RQ TLAST" *)
    output wire rq_last,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 RQ TVALID" *)
    output wire rq_valid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 RQ TREADY" *)
    input wire rq_ready
);
    // The PHY setup sequence only drives low. The board pull-up supplies high.
    wire mdio_low;
    assign j17_read_clk = pcie_clk;
    assign j17_write_we = j17_write_en;
    OBUFT mdio_pad (.I(1'b0), .T(!mdio_low), .O(mdio));

    wire reset, admit_command, admit_cq, cq_tail_owned, dma_rc_pending;
    wire dma_rq_valid, dma_rq_ready, dma_cq_ready;
    wire allow_cq = admit_cq || (!pcie_reset && !requester_link_reset && cq_tail_owned);
    assign cq_ready = allow_cq && dma_cq_ready;
    network_requester_drain guard (
        .clk(pcie_clk), .reset(pcie_reset), .bme(bme), .recovery_request(recovery_request), .requester_link_reset(requester_link_reset),
        .dma_rq_valid(dma_rq_valid), .dma_rq_last(rq_last), .endpoint_rq_ready(rq_ready),
        .dma_rc_pending(dma_rc_pending), .completer_idle(!cc_valid && !cq_tail_owned),
        .admit_command(admit_command), .admit_cq(admit_cq), .dma_reset(reset), .endpoint_rq_valid(rq_valid),
        .dma_rq_ready(dma_rq_ready), .recovery_ack(recovery_ack)
    );
    assign rc_ready = 1'b1;
    assign cc_last = 1'b1;
    assign cc_user = 0;

    scu200_network_datapath #(.RX_WIDTH(8)) application (
        .clk(pcie_clk), .reset(reset), .bme(bme), .init_clk(network_init_clk), .admit_command(admit_command),
        .raw_valid(raw_valid), .raw_last(raw_last), .raw_data(raw_data),
        .raw_abort(raw_abort), .raw_transport_reset(raw_transport_reset),
        .raw_frame_id(raw_frame_id), .raw_camera(raw_camera), .raw_ready(raw_ready),
        .raw_frame_done(raw_frame_done), .raw_error(raw_error),
        .j17_write_clk(j17_write_clk), .j17_write_en(j17_write_en),
        .j17_write_addr(j17_write_addr), .j17_write_data(j17_write_data),
        .j17_read_en(j17_read_en), .j17_read_addr(j17_read_addr), .j17_read_data(j17_read_data),
        .rx_clk(rx_clk), .rx_data(rx_data), .rx_dv(rx_dv), .rx_er(rx_er), .mdc(mdc), .phy_reset_n(phy_reset_n), .mdio_low(mdio_low),
        .cq_data(cq_data), .cq_user(cq_user), .cq_keep(cq_keep), .cq_last(cq_last), .cq_valid(cq_valid && allow_cq), .cq_ready(dma_cq_ready), .cq_tail_owned(cq_tail_owned),
        .rc_data(rc_data), .rc_user(rc_user[42:0]), .rc_valid(rc_valid), .rc_pending(dma_rc_pending),
        .cc_data(cc_data), .cc_keep(cc_keep), .cc_valid(cc_valid), .cc_ready(cc_ready),
        .rq_data(rq_data), .rq_user(rq_user), .rq_keep(rq_keep), .rq_valid(dma_rq_valid), .rq_last(rq_last), .rq_ready(dma_rq_ready)
    );
endmodule
