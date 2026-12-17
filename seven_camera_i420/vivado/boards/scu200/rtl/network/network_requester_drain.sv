`timescale 1ns/1ps

// Drain outstanding PCIe requests and completions before acknowledging recovery.
module network_requester_drain (
    input  logic clk, reset, bme,
    input  logic recovery_request, requester_link_reset,
    input  logic dma_rq_valid, dma_rq_last, endpoint_rq_ready,
    input  logic dma_rc_pending, completer_idle,
    output logic admit_command, admit_cq, dma_reset,
    output logic endpoint_rq_valid, dma_rq_ready,
    output logic recovery_ack
);
    logic recovery_latched, drained_latched, rq_offered, rq_tail_owned;

    wire recovering = recovery_request || recovery_latched;
    wire drain_complete = requester_link_reset ||
                          (!rq_offered && !rq_tail_owned && !dma_rc_pending && completer_idle);
    wire preserve_request = rq_offered || rq_tail_owned;
    wire permit_request = !reset && !requester_link_reset &&
                          ((!recovering && bme) || preserve_request);

    assign admit_cq = !reset && !recovering && !requester_link_reset;
    assign admit_command = admit_cq && bme;
    assign endpoint_rq_valid = dma_rq_valid && permit_request;
    assign dma_rq_ready = endpoint_rq_ready && permit_request;
    // Link reset invalidates any ownership that cannot finish on this link.
    assign dma_reset = reset || requester_link_reset || (recovering && drain_complete);
    assign recovery_ack = !reset && recovering && drained_latched;

    always_ff @(posedge clk) begin
        if (reset) begin
            recovery_latched <= 1'b0;
            drained_latched <= 1'b0;
        end else begin
            if (recovery_request)
                recovery_latched <= 1'b1;
            else if (drained_latched)
                recovery_latched <= 1'b0;
            drained_latched <= recovering && drain_complete;
        end

        if (reset || requester_link_reset) begin
            rq_offered <= 1'b0;
            rq_tail_owned <= 1'b0;
        end else begin
            rq_offered <= endpoint_rq_valid && !endpoint_rq_ready;
            if (endpoint_rq_valid && endpoint_rq_ready)
                rq_tail_owned <= !dma_rq_last;
        end
    end
endmodule
