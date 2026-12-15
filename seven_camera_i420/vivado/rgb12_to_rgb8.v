// Optional combinational bridge. Both ports share one clock and use full pixel pairs.
module rgb12_to_rgb8 (
    input  wire [71:0] s_data,
    input  wire s_valid, s_sof, s_eol,
    output wire s_ready,
    output wire [47:0] m_data,
    output wire m_valid, m_sof, m_eol,
    input  wire m_ready
);
    // Two RGB pixels, most significant component first: R1 B1 G1 R0 B0 G0.
    assign m_data = {s_data[71:64], s_data[59:52], s_data[47:40],
                     s_data[35:28], s_data[23:16], s_data[11:4]};
    assign m_valid = s_valid;
    assign m_sof = s_sof;
    assign m_eol = s_eol;
    assign s_ready = m_ready;
endmodule
