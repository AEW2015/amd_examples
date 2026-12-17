// KU040 receiver for the Digilent FMC PCAM translated LVDS outputs.
module camera_rx #(parameter TUNE = 0) (
                 input hs_clk_p, hs_clk_n, input [1:0] hs_p, hs_n,
                 input lp0_p, lp0_n, lpclk_p, lpclk_n, input reset, input mode, input debug_clk,
                 input [17:0] tap_settings, input load_taps, input [25:0] debug_status,
                 output [255:0] monitor, output byte_clk, rx_reset, output [31:0] token, output valid);
  wire cam_pwup_debug=!reset;
  wire hs_clk_i, hs_clk;
  wire [1:0] serial;
  wire [7:0] lane0, lane1;
  IBUFDS #(.DIFF_TERM("TRUE")) cb(.I(hs_clk_p),.IB(hs_clk_n),.O(hs_clk_i));
  BUFGCE hsb(.I(hs_clk_i),.CE(1'b1),.O(hs_clk));
  BUFGCE_DIV #(.BUFGCE_DIVIDE(4)) by4(.I(hs_clk_i),.CE(1'b1),.CLR(1'b0),.O(byte_clk));
  IBUFDS #(.DIFF_TERM("TRUE")) d0(.I(hs_p[0]),.IB(hs_n[0]),.O(serial[0]));
  IBUFDS #(.DIFF_TERM("TRUE")) d1(.I(hs_p[1]),.IB(hs_n[1]),.O(serial[1]));
  wire [1:0] sampled_data;
  genvar lane;
  for(lane=0;lane<2;lane=lane+1) begin : sample_delay
    IDELAYE3 #(.DELAY_FORMAT("COUNT"),.DELAY_SRC("IDATAIN"),.DELAY_TYPE(TUNE ? "VAR_LOAD" : "FIXED"),
               .DELAY_VALUE(150),.SIM_DEVICE("ULTRASCALE")) delay_cell
      (.IDATAIN(serial[lane]),.DATAIN(1'b0),.DATAOUT(sampled_data[lane]),
       .CLK(TUNE ? byte_clk : 1'b0),.CE(1'b0),.INC(1'b0),.LOAD(TUNE && load_taps),
       .CNTVALUEIN(TUNE ? tap_settings[9*lane+:9] : 9'd0),
       .CNTVALUEOUT(),.CASC_IN(1'b0),.CASC_RETURN(1'b0),.CASC_OUT(),
       .EN_VTC(1'b0),.RST(reset));
  end
  ISERDESE3 #(.DATA_WIDTH(8),.FIFO_ENABLE("FALSE"),.IS_CLK_B_INVERTED(1'b1),.SIM_DEVICE("ULTRASCALE")) s0
    (.CLK(hs_clk),.CLK_B(hs_clk),.CLKDIV(byte_clk),.D(sampled_data[0]),.RST(reset),.FIFO_RD_CLK(1'b0),.FIFO_RD_EN(1'b0),.Q(lane0),.FIFO_EMPTY(),.INTERNAL_DIVCLK());
  ISERDESE3 #(.DATA_WIDTH(8),.FIFO_ENABLE("FALSE"),.IS_CLK_B_INVERTED(1'b1),.SIM_DEVICE("ULTRASCALE")) s1
    (.CLK(hs_clk),.CLK_B(hs_clk),.CLKDIV(byte_clk),.D(sampled_data[1]),.RST(reset),.FIFO_RD_CLK(1'b0),.FIFO_RD_EN(1'b0),.Q(lane1),.FIFO_EMPTY(),.INTERNAL_DIVCLK());
  (* ASYNC_REG="TRUE" *) reg [1:0] lp_p=2'b11,lp_n=2'b11;
  always @(posedge byte_clk) begin lp_p<={lp_p[0],lp0_p}; lp_n<={lp_n[0],lp0_n}; end
  (* ASYNC_REG="TRUE" *) reg [1:0] reset_sync=2'b11;
  always @(posedge byte_clk or posedge reset)
    if (reset) reset_sync<=2'b11; else reset_sync<={reset_sync[0],1'b0};
  assign rx_reset=reset_sync[1];
  wire active=!(lp_p[1] && lp_n[1]);
  wire [31:0] parser_frames, error_header, parser_crc;

  csi2_parser parser(.clk(byte_clk),.reset(rx_reset),.active(active),.raw({lane1,lane0}),.expected_width(mode ? 16'd1296 : 16'd640),.token(token),.valid(valid),.frame_count(parser_frames),.error_header(error_header),.line_crc(parser_crc));
  reg [31:0] ticks=0, pixels=0, lines=0, errors=0, frames_ok=0, frames_bad=0;
  reg [31:0] frame_pixels=0, frame_lines=0; reg in_frame=0, frame_error=0;
  reg [31:0] last_fs_tick=0, frame_interval=0; reg have_fs=0;
  reg [15:0] last_pixel=0;
  always @(posedge byte_clk) begin
    if(rx_reset) begin ticks<=0;pixels<=0;lines<=0;errors<=0;frames_ok<=0;frames_bad<=0;frame_pixels<=0;frame_lines<=0;in_frame<=0;frame_error<=0;last_pixel<=0;last_fs_tick<=0;frame_interval<=0;have_fs<=0; end
    else begin
      ticks<=ticks+1;
      if(valid) case(token[18:16])
        0: if(in_frame) begin pixels<=pixels+2;frame_pixels<=frame_pixels+2;last_pixel<=token[15:0]; end
        1: begin if(have_fs) frame_interval<=ticks-last_fs_tick; last_fs_tick<=ticks; have_fs<=1; if(in_frame) frames_bad<=frames_bad+1; in_frame<=1;frame_error<=0;frame_pixels<=0;frame_lines<=0; end
        2: if(in_frame) begin if(!frame_error && frame_pixels==(mode ? 32'd1259712 : 32'd307200) && frame_lines==(mode ? 32'd972 : 32'd480)) frames_ok<=frames_ok+1; else frames_bad<=frames_bad+1;in_frame<=0;end
        3: begin lines<=lines+1;if(in_frame) begin frame_lines<=frame_lines+1;if(token[0]) frame_error<=1;end if(token[0]) errors<=errors+1;end
        4: begin errors<=errors+1;if(in_frame) frame_error<=1;end
        default: ;
      endcase
    end
  end
  // Request/acknowledge snapshot: all multi-bit statistics remain stable in
  // the byte domain until the debug domain has received the acknowledgment.
  reg snapshot_req=0;
  (* ASYNC_REG="TRUE" *) reg [1:0] req_sync=0, ack_sync=0;
  reg snapshot_ack=0;
  reg [31:0] snap_ticks=0, snap_interval=0, snap_lines=0, snap_errors=0;
  reg [31:0] snap_ok=0, snap_bad=0, snap_crc_debug=0;
  always @(posedge byte_clk) begin
    req_sync <= {req_sync[0],snapshot_req};
    if (req_sync[1] != snapshot_ack) begin
      snap_ticks<=ticks; snap_interval<=frame_interval; snap_lines<=lines;
      snap_errors<=errors; snap_ok<=frames_ok; snap_bad<=frames_bad;
      snap_crc_debug<=parser_crc;
      snapshot_ack<=req_sync[1];
    end
  end
  reg [31:0] t2=0,p2=0,l2=0,e2=0,ok2=0,b2=0,line_crc=0;
  reg snapshot_wait=0;
  always @(posedge debug_clk) begin
    ack_sync <= {ack_sync[0],snapshot_ack};
    if (!snapshot_wait) begin
      snapshot_req<=~snapshot_req;
      snapshot_wait<=1;
    end else if (ack_sync[1]==snapshot_req) begin
      t2<=snap_ticks; p2<=snap_interval; l2<=snap_lines; e2<=snap_errors;
      ok2<=snap_ok; b2<=snap_bad;
      line_crc<=snap_crc_debug;
      snapshot_wait<=0;
    end
  end
  (* ASYNC_REG="TRUE" *) reg [2:0] clk_observe=0, lpclk_p_observe=0, lpclk_n_observe=0, active_observe=0;
  reg [31:0] hs_changes=0; reg [31:0] clk_status=0;
  always @(posedge debug_clk) begin
    clk_observe<={clk_observe[1:0],hs_clk_i};
    lpclk_p_observe<={lpclk_p_observe[1:0],lpclk_p};
    lpclk_n_observe<={lpclk_n_observe[1:0],lpclk_n};
    active_observe<={active_observe[1:0],active};
    if (clk_observe[2]!=clk_observe[1]) hs_changes<=hs_changes+1;
    clk_status<={debug_status,mode,cam_pwup_debug,lpclk_p_observe[2],lpclk_n_observe[2],clk_observe[2],active_observe[2]};
  end
  assign monitor = {t2,p2,l2,e2,ok2,b2,TUNE ? line_crc : hs_changes,clk_status};
endmodule
