`timescale 1ns/1ps

// Boundary between the free-running camera and the dual-clock AXI4-Stream
// Data FIFO. Each beat carries a complete word, timestamp and frame tag.
// A full FIFO cannot stall the sensor. Finish any pending transfer, enqueue
// one ordered abort marker and discard incoming data until the next SOF.
module camera_word_cdc (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 source_clk CLK",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME source_clk, ASSOCIATED_BUSIF M_WORD, ASSOCIATED_RESET fifo_aresetn, FREQ_HZ 100000000" *)
    input wire source_clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 store_clk CLK",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME store_clk, ASSOCIATED_BUSIF S_WORD, ASSOCIATED_RESET store_reset, FREQ_HZ 125000000" *)
    input wire store_clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 store_reset RST",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME store_reset, POLARITY ACTIVE_HIGH" *)
    input wire store_reset,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 fifo_aresetn RST",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME fifo_aresetn, POLARITY ACTIVE_LOW" *)
    output wire fifo_aresetn,
    input wire in_valid, in_sof, in_eol, in_fault, in_metadata_valid,
    input wire [31:0] in_data,
    input wire [63:0] in_frame_id, in_ticks,
    output wire out_valid, out_sof, out_eol, out_fault, out_metadata_valid,
    output wire [31:0] out_data,
    output wire [63:0] out_frame_id, out_ticks,
    output wire overflow_seen,

    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_WORD TDATA" *)
    output logic [167:0] tx_data,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_WORD TVALID" *)
    output logic tx_valid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_WORD TREADY" *)
    input wire tx_ready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_WORD TDATA" *)
    input wire [167:0] rx_data,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_WORD TVALID" *)
    input wire rx_valid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_WORD TREADY" *)
    output wire rx_ready
);
    wire source_reset;
    logic wait_sof, abort_pending, input_fault_seen, overflow_source;
    wire abort_word = abort_pending || (in_fault && !input_fault_seen);
    wire source_word = in_valid && (!wait_sof || in_sof) && !in_fault;
    wire can_load = !tx_valid || tx_ready;

    xpm_cdc_sync_rst #(.DEST_SYNC_FF(4), .INIT(1), .INIT_SYNC_FF(1)) reset_sync (
        .src_rst(store_reset), .dest_clk(source_clk), .dest_rst(source_reset)
    );
    assign fifo_aresetn = !source_reset;
    xpm_cdc_single #(.DEST_SYNC_FF(3), .INIT_SYNC_FF(1), .SRC_INPUT_REG(0)) overflow_sync (
        .src_clk(source_clk), .src_in(overflow_source), .dest_clk(store_clk), .dest_out(overflow_seen)
    );

    always_ff @(posedge source_clk) begin
        if (source_reset) begin
            tx_valid <= 0;
            wait_sof <= 1;
            abort_pending <= 0;
            input_fault_seen <= 0;
            overflow_source <= 0;
        end else begin
            input_fault_seen <= in_fault;
            // Hold both TVALID and TDATA stable while the FIFO is stalled.
            if (can_load) begin
                tx_valid <= abort_word || source_word;
                tx_data <= abort_word ? {4'b0, 1'b1, 163'b0} :
                    {5'b0, in_sof, in_eol, in_metadata_valid, in_data, in_frame_id, in_ticks};
            end
            if (abort_word) begin
                abort_pending <= !can_load;
                wait_sof <= 1;
            end else if (source_word) begin
                wait_sof <= !can_load;
                if (!can_load) begin
                    abort_pending <= 1;
                    overflow_source <= 1;
                end
            end
        end
    end

    assign rx_ready = !store_reset;
    assign out_valid = rx_valid && rx_ready;
    assign {out_fault, out_sof, out_eol, out_metadata_valid, out_data,
            out_frame_id, out_ticks} = rx_data[163:0];
endmodule
