// Two slots per camera. Only the packed PCIe reader may release a scheduled slot.
module camera_frame_pool (
    input wire clk, reset,
    input wire [128:0] j31_request, j26_request, dvp_request,
    output wire [65:0] j31_allocation, j26_allocation, dvp_allocation,
    input wire [65:0] j31_completion, j26_completion, dvp_completion,
    output wire job_valid,
    input wire job_ready,
    output wire [1:0] job_camera,
    output wire job_slot,
    output wire [63:0] job_token, job_frame_id, job_ticks,

    input wire raw_done,
    input wire [1:0] raw_camera,
    input wire raw_slot,
    input wire [63:0] raw_token,
    output wire [95:0] admission_drops, rejected_frames, stale_writes,
    output reg [31:0] stale_raw
);
    localparam [31:0] epoch = 1;
    wire [2:0] capture_start, capture_done, capture_good, capture_grant, capture_slot;
    wire [191:0] capture_frame_id, capture_ticks, capture_token, capture_done_token;
    wire [128:0] request [0:2];
    wire [65:0] completion [0:2], allocation [0:2];
    assign {request[2], request[1], request[0]} = {dvp_request, j26_request, j31_request};
    assign {completion[2], completion[1], completion[0]} = {dvp_completion, j26_completion, j31_completion};
    assign {dvp_allocation, j26_allocation, j31_allocation} = {allocation[2], allocation[1], allocation[0]};
    for (genvar i=0; i<3; i++) begin : ports
        assign {capture_start[i], capture_frame_id[i*64+:64], capture_ticks[i*64+:64]} = request[i];
        assign {capture_done[i], capture_good[i], capture_done_token[i*64+:64]} = completion[i];
        assign allocation[i] = {capture_grant[i], capture_slot[i], capture_token[i*64+:64]};
    end
    localparam integer DESC_WIDTH = 193;
    localparam [2:0] FREE = 0, WRITING = 1, QUEUED = 2, SCHEDULED = 3, LEASED = 4;

    wire [2:0] queue_valid, queue_ready, raw_matches;
    wire [3*DESC_WIDTH-1:0] queue_desc;
    wire schedule_valid;
    wire [DESC_WIDTH-1:0] schedule_desc;
    assign job_valid = schedule_valid && !reset;
    assign {job_slot, job_token, job_frame_id, job_ticks} = schedule_desc;

    frame_scheduler #(.DESC_WIDTH(DESC_WIDTH)) dispatch (
        .clk, .reset, .in_valid(queue_valid), .in_ready(queue_ready), .in_desc(queue_desc),
        .out_valid(schedule_valid), .out_ready(job_ready && !reset),
        .out_camera(job_camera), .out_desc(schedule_desc)
    );

    always @(posedge clk) begin
        if (reset) begin
            stale_raw <= 0;
        end else begin
            if (raw_done && !(|raw_matches)) stale_raw <= stale_raw + 1'b1;
        end
    end

    for (genvar camera = 0; camera < 3; camera = camera + 1) begin : source
        localparam [1:0] CAMERA = camera;
        reg [2:0] state [0:1];
        reg [63:0] token [0:1];
        reg [63:0] frame_id [0:1];
        reg [63:0] ticks [0:1];
        reg [29:0] serial;
        reg [31:0] drops, malformed, old_writes;

        wire writer_slot = state[1] == WRITING;
        wire writer_busy = writer_slot || state[0] == WRITING;
        wire have_space = state[0] == FREE || state[1] == FREE;
        wire finish_write = capture_done[camera] && writer_busy &&
                            capture_done_token[camera*64 +: 64] == token[writer_slot];
        wire [1:0] queued = {state[1] == QUEUED, state[0] == QUEUED};
        // While the scheduler holds one descriptor, that slot is SCHEDULED.
        // With only one writer and two slots, at most one slot can be QUEUED.
        wire queued_slot = queued[1];
        wire [1:0] raw_release;

        assign capture_slot[camera] = state[0] != FREE;
        assign capture_grant[camera] = !reset && capture_start[camera] && have_space && !writer_busy;
        assign capture_token[camera*64 +: 64] = {epoch, CAMERA, serial};
        assign queue_valid[camera] = !reset && (|queued);
        assign queue_desc[camera*DESC_WIDTH +: DESC_WIDTH] =
            {queued_slot, token[queued_slot], frame_id[queued_slot], ticks[queued_slot]};
        assign admission_drops[camera*32 +: 32] = drops;
        assign rejected_frames[camera*32 +: 32] = malformed;
        assign stale_writes[camera*32 +: 32] = old_writes;
        assign raw_matches[camera] = |raw_release;

        always @(posedge clk) begin
            if (reset) begin
                serial <= 0;
                drops <= 0;
                malformed <= 0;
                old_writes <= 0;
            end else begin
                if (capture_grant[camera]) serial <= serial + 1'b1;
                if (capture_start[camera] && !capture_grant[camera]) drops <= drops + 1'b1;
                if (capture_done[camera] && !finish_write) old_writes <= old_writes + 1'b1;
                if (finish_write && !capture_good[camera]) malformed <= malformed + 1'b1;
            end
        end

        for (genvar slot = 0; slot < 2; slot = slot + 1) begin : bank
            localparam SLOT = (slot != 0);
            assign raw_release[slot] = raw_done && raw_camera == CAMERA && raw_slot == SLOT &&
                                       state[slot] == LEASED && raw_token == token[slot];

            always @(posedge clk) begin
                if (reset) begin
                    state[slot] <= FREE;
                end else case (state[slot])
                    FREE: if (capture_grant[camera] && capture_slot[camera] == SLOT) begin
                        state[slot] <= WRITING;
                        token[slot] <= capture_token[camera*64 +: 64];
                        frame_id[slot] <= capture_frame_id[camera*64 +: 64];
                        ticks[slot] <= capture_ticks[camera*64 +: 64];
                    end
                    WRITING: if (finish_write && writer_slot == SLOT)
                        state[slot] <= capture_good[camera] ? QUEUED : FREE;
                    QUEUED: if (queue_valid[camera] && queue_ready[camera] && queued_slot == SLOT)
                        state[slot] <= SCHEDULED;
                    SCHEDULED: if (job_valid && job_ready && job_camera == CAMERA && job_slot == SLOT) begin
                        state[slot] <= LEASED;
                    end
                    LEASED: if (raw_release[slot]) state[slot] <= FREE;
                    default: state[slot] <= FREE;
                endcase
            end
        end
    end
endmodule
