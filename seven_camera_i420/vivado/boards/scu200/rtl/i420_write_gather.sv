`timescale 1ns/1ps
// Gather aligned AXI writes with per-byte strobes and an end-of-frame fence.
module i420_write_gather #(
    parameter int WRITE_QUEUE_DEPTH = 16,
    parameter int WRITE_GATHER_LINES = 4,
    parameter int WRITE_OUTSTANDING = 8,
    localparam int QUEUE_BITS = $clog2(WRITE_QUEUE_DEPTH),
    localparam int GATHER_BITS = WRITE_GATHER_LINES > 1 ? $clog2(WRITE_GATHER_LINES) : 1,
    localparam int RESPONSE_BITS = $clog2(WRITE_OUTSTANDING+1)
) (
    input logic clk, reset,
    input logic soft_reset,
    output logic soft_reset_done,
    input logic write_valid, write_flush,
    output logic write_ready, write_idle, write_error,
    input logic [63:0] write_address,
    input logic [31:0] write_word,
    output logic awvalid,
    input logic awready,
    output logic [63:0] awaddr,
    output wire [7:0] awlen,
    output logic wvalid,
    input logic wready,
    output logic [255:0] wdata,
    output logic [31:0] wstrb,
    output wire wlast,
    input logic bvalid,
    output logic bready,
    input logic [1:0] bresp
);
    typedef enum logic [1:0] {WRITE_IDLE, WRITE_SEND} write_state_t;
    typedef enum logic [1:0] {ONLINE, DRAIN, HOLD_RESET} reset_state_t;
    write_state_t write_state;
    reset_state_t reset_state;
    wire memory_reset = reset || reset_state == HOLD_RESET;
    wire clients_online = !reset && !soft_reset && reset_state == ONLINE;
    wire flush_requested = write_flush || reset_state == DRAIN;
    wire writes_drained;

    // A capture fault can abandon a picture, but the AXI master must finish
    // any advertised request and retire its responses before clearing state.
    always_ff @(posedge clk) begin
        if (reset) reset_state <= ONLINE;
        else case (reset_state)
            ONLINE: if (soft_reset) reset_state <= DRAIN;
            DRAIN: if (writes_drained) reset_state <= HOLD_RESET;
            HOLD_RESET: if (!soft_reset) reset_state <= ONLINE;
            default: reset_state <= ONLINE;
        endcase
    end
    assign soft_reset_done = !reset && reset_state == HOLD_RESET;

    // Credit comes only from registered occupancy. Accepted words retain
    // their absolute physical address until the gather engine takes them.
    logic [1:0] word_count;
    logic word_head, word_tail;
    logic [95:0] word0, word1;
    wire word_empty = word_count == 0;
    wire word_full = word_count == 2;
    wire flush_lines = flush_requested && word_empty;
    wire push_word = write_valid && write_ready;
    wire pop_word;
    wire [63:0] queued_write_address;
    wire [31:0] queued_write_word;
    assign {queued_write_address,queued_write_word} = word_head ? word1 : word0;

    assign write_ready = clients_online && !write_flush && !word_full;
    always_ff @(posedge clk) begin
        if (memory_reset) begin
            word_count <= 0;
            word_head <= 0;
            word_tail <= 0;
        end else begin
            if (push_word) begin
                if (word_tail) word1 <= {write_address,write_word};
                else word0 <= {write_address,write_word};
                word_tail <= !word_tail;
            end
            if (pop_word) word_head <= !word_head;
            case ({push_word,pop_word})
                2'b10: word_count <= word_count + 1'b1;
                2'b01: word_count <= word_count - 1'b1;
                default: ;
            endcase
        end
    end

    logic [WRITE_GATHER_LINES-1:0] dirty_lines;
    logic [63:0] line_address [WRITE_GATHER_LINES];
    logic [255:0] line_data [WRITE_GATHER_LINES];
    logic [31:0] line_mask [WRITE_GATHER_LINES];
    logic [GATHER_BITS-1:0] choose_line, flush_line, next_victim;
    logic found_free, found_line;
    logic [QUEUE_BITS:0] queued_in, queued_out;
    (* ram_style = "distributed" *) logic [351:0] write_queue [WRITE_QUEUE_DEPTH];
    logic sent_address, sent_data;
    logic [RESPONSE_BITS-1:0] awaiting_response;
    wire queue_empty = queued_in == queued_out;
    wire queue_full = (queued_in - queued_out) == (QUEUE_BITS+1)'(WRITE_QUEUE_DEPTH);
    wire [63:0] aligned_write = {queued_write_address[63:5],5'd0};
    wire take_word = pop_word && queued_write_address[1:0] == 0;
    wire [GATHER_BITS-1:0] enqueue_index = flush_lines ? flush_line : choose_line;
    wire enqueue = !queue_full && ((flush_lines && dirty_lines != 0) ||
                                  (take_word && !(found_line || found_free)));
    wire issued = write_state == WRITE_SEND && (sent_address || awready) && (sent_data || wready);
    wire confirmed = bvalid && bready;

    always_comb begin
        choose_line = next_victim;
        flush_line = 0;
        found_free = 0;
        found_line = 0;
        for (int i=0; i<WRITE_GATHER_LINES; ++i) begin
            if (dirty_lines[i]) flush_line = GATHER_BITS'(i);
            else if (!found_free) begin
                choose_line = GATHER_BITS'(i);
                found_free = 1;
            end
        end
        for (int i=0; i<WRITE_GATHER_LINES; ++i) begin
            if (dirty_lines[i] && line_address[i] == aligned_write) begin
                choose_line = GATHER_BITS'(i);
                found_line = 1;
            end
        end
    end

    // A flush drains the ingress prefix into the gather engine first.
    // Soft reset blocks new words while it retires every accepted word.
    assign pop_word = !memory_reset && !word_empty && (found_line || found_free || !queue_full);
    assign writes_drained = word_empty && dirty_lines == 0 && queue_empty &&
                            write_state == WRITE_IDLE && awaiting_response == 0;
    assign write_idle = clients_online && writes_drained;
    assign awvalid = !memory_reset && write_state == WRITE_SEND && !sent_address;
    assign wvalid = !memory_reset && write_state == WRITE_SEND && !sent_data;
    assign awlen = 0;
    assign wlast = 1;
    assign bready = !memory_reset && awaiting_response != 0;

    // Merge nearby narrow writes, including interleaved Cb/Cr words. An
    // evicted partial line carries only its accumulated byte enables.
    always_ff @(posedge clk) begin
        if (memory_reset) begin
            dirty_lines <= 0;
            next_victim <= 0;
            queued_in <= 0;
            queued_out <= 0;
            awaiting_response <= 0;
            write_state <= WRITE_IDLE;
            write_error <= 0;
        end else begin
            if (pop_word && !take_word) write_error <= 1;
            if (enqueue) begin
                write_queue[queued_in[QUEUE_BITS-1:0]] <= {
                    line_address[enqueue_index],line_mask[enqueue_index],line_data[enqueue_index]};
                queued_in <= queued_in + 1'b1;
                dirty_lines[enqueue_index] <= 0;
            end
            if (take_word) begin
                dirty_lines[choose_line] <= 1;
                line_address[choose_line] <= aligned_write;
                line_data[choose_line][{queued_write_address[4:2],5'd0} +: 32] <= queued_write_word;
                if (found_line)
                    line_mask[choose_line][{queued_write_address[4:2],2'd0} +: 4] <= 4'hf;
                else begin
                    line_mask[choose_line] <= 32'hf << {queued_write_address[4:2],2'd0};
                    next_victim <= choose_line == GATHER_BITS'(WRITE_GATHER_LINES-1) ? '0 : choose_line + 1'b1;
                end
            end
            case ({issued,confirmed})
                2'b10: awaiting_response <= awaiting_response + 1'b1;
                2'b01: awaiting_response <= awaiting_response - 1'b1;
                default: ;
            endcase
            if (confirmed && bresp != 0) write_error <= 1;

            // Requests share one implicit AXI ID. Accept ordered write
            // responses while up to WRITE_OUTSTANDING lines are in flight.
            case (write_state)
                WRITE_IDLE: if (!queue_empty && awaiting_response < RESPONSE_BITS'(WRITE_OUTSTANDING)) begin
                    {awaddr,wstrb,wdata} <= write_queue[queued_out[QUEUE_BITS-1:0]];
                    queued_out <= queued_out + 1'b1;
                    sent_address <= 0;
                    sent_data <= 0;
                    write_state <= WRITE_SEND;
                end
                WRITE_SEND: begin
                    if (awready) sent_address <= 1;
                    if (wready) sent_data <= 1;
                    if (issued) write_state <= WRITE_IDLE;
                end
                default: write_state <= WRITE_IDLE;
            endcase
        end
    end
endmodule
