// One AXI DataMover command per pitched row. A packet FIFO holds the row
// until its memory status has arrived. Only a successful row reaches PCR1.
module scu200_raw_preview_reader (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME clk, FREQ_HZ 125000000, ASSOCIATED_BUSIF CMD:STS:LINE, ASSOCIATED_RESET reset" *)
    input wire clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 reset RST",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME reset, POLARITY ACTIVE_HIGH" *)
    input wire reset,
    input wire host_bme, cal_done_async,
    output wire enable,
    input wire job_valid,
    output wire job_ready,
    input wire [1:0] job_camera,
    input wire job_slot,
    input wire [63:0] job_token, job_frame_id,
    output reg [1:0] release_camera,
    output reg release_slot,
    output reg [63:0] release_token,
    output wire release_valid,

    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 CMD TDATA" *)
    output wire [71:0] cmd_data,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 CMD TVALID" *)
    output wire cmd_valid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 CMD TREADY" *)
    input wire cmd_ready,

    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 STS TDATA" *)
    input wire [7:0] status_data,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 STS TKEEP" *)
    input wire [0:0] status_keep,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 STS TLAST" *)
    input wire status_last,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 STS TVALID" *)
    input wire status_valid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 STS TREADY" *)
    output wire status_ready,

    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 LINE TDATA" *)
    input wire [255:0] line_data,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 LINE TKEEP" *)
    input wire [31:0] line_keep,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 LINE TLAST" *)
    input wire line_last,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 LINE TVALID" *)
    input wire line_valid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 LINE TREADY" *)
    output wire line_ready,

    output wire raw_valid, raw_last, raw_abort,
    output wire [255:0] raw_data,
    output reg [31:0] raw_frame_id,
    output wire [1:0] raw_camera,
    input wire raw_ready, raw_frame_done, raw_error, raw_transport_reset,
    output reg error
);
    wire calibrated;
    xpm_cdc_single #(.DEST_SYNC_FF(3), .INIT_SYNC_FF(1), .SRC_INPUT_REG(0)) cal_status (
        .src_clk(1'b0), .src_in(cal_done_async), .dest_clk(clk), .dest_out(calibrated)
    );
    assign enable = host_bme && calibrated && !reset;
    localparam IDLE=0, COMMAND=1, STATUS=2, STREAM=3, FINISH=4, RELEASE=5;
    reg [2:0] state;
    reg [11:0] row;
    reg [31:0] address;
    reg [5:0] beat;
    reg discard;
    wire luma = row < 1088;
    wire final_row = row == 2175;
    wire last_beat = beat == (luma ? 59 : 29);
    wire fault = (state == STATUS && status_valid &&
                  (!status_keep[0] || !status_last || status_data != {4'h8,row[3:0]})) ||
                 (state == STREAM && line_valid &&
                  (!(&line_keep) || line_last != last_beat));
    wire cancel = discard || fault || raw_error || raw_transport_reset || !enable;
    assign job_ready = state == IDLE && enable && !raw_transport_reset && !raw_error;
    // PG022 normal command, 32-bit address, aligned INCR, EOF per row.
    assign cmd_data = {4'd0,row[3:0],address,8'h40,1'b1,
                       luma ? 23'd1920 : 23'd960};
    assign cmd_valid = state == COMMAND;
    assign status_ready = state == STATUS;
    assign line_ready = state == STREAM && (raw_ready || cancel);
    assign raw_camera = release_camera + 2'd1;
    assign raw_data = line_data;
    assign raw_valid = state == STREAM && line_valid && !cancel;
    assign raw_last = raw_valid && final_row && line_last;
    assign raw_abort = state != IDLE && cancel;
    assign release_valid = state == RELEASE;

    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            discard <= 0;
            error <= 0;
            release_camera <= 0;
            release_slot <= 0;
            release_token <= 0;
            raw_frame_id <= 0;
            row <= 0;
            address <= 0;
            beat <= 0;
        end else begin
            if (state != IDLE && cancel) begin discard <= 1; error <= 1; end
            case (state)
                IDLE: if (job_valid && job_ready) begin
                    release_camera <= job_camera;
                    release_slot <= job_slot;
                    release_token <= job_token;
                    raw_frame_id <= job_frame_id[31:0];
                    address <= 32'hB0000000 + {7'd0, job_camera, job_slot, 22'd0};
                    row <= 0;
                    state <= COMMAND;
                end
                // Once offered, a command must complete even if the host resets.
                COMMAND: if (cmd_ready) state <= STATUS;
                STATUS: if (status_valid) begin beat <= 0; state <= STREAM; end
                STREAM: if (line_valid && line_ready) begin
                    beat <= beat + 1'b1;
                    if (line_last) begin
                        if (cancel) state <= RELEASE;
                        else if (final_row) state <= raw_frame_done ? RELEASE : FINISH;
                        else begin
                            address <= address + (luma ? 2048 : 1024);
                            row <= row + 1'b1;
                            state <= COMMAND;
                        end
                    end
                end
                FINISH: if (raw_frame_done || cancel) state <= RELEASE;
                RELEASE: begin state <= IDLE; discard <= 0; end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
