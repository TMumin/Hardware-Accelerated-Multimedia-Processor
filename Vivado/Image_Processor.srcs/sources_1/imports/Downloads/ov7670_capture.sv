`timescale 1ns / 1ps
// OV7670 RGB565 capture, camera PCLK domain. Produces 32-bit words {pixel1, pixel0} (pixel = 0000RRRR GGGGBBBB,
// RGB444 from RGB565) for the DDR3 frame buffer FIFO. Guarantees exactly 320 words per line (pads short lines,
// drops extra data) so the writer's 16-word bursts stay aligned. wr_data = {junk, sof, word}.
//   sof  : first word of a frame      junk : the frame lost data (FIFO full) or this is alignment padding
module ov7670_capture (
    input  logic        pclk,
    input  logic        rst_async,           // any domain; synchronised here
    input  logic        cam_vsync, cam_href,
    input  logic [7:0]  cam_d,
    input  logic        fifo_full,
    output logic        wr_en,
    output logic [33:0] wr_data
);
    (* ASYNC_REG = "TRUE" *) logic r1 = 1'b1, r2 = 1'b1;
    always_ff @(posedge pclk) begin r1 <= rst_async; r2 <= r1; end
    wire rst = r2;

    logic       vs_q, href_q, href_p;
    logic [7:0] d_q;
    always_ff @(posedge pclk) begin vs_q <= cam_vsync; href_q <= cam_href; href_p <= href_q; d_q <= cam_d; end

    logic [7:0]  hi;
    logic [15:0] pix0;
    logic        byte_ph, pix_ph, sof_pending, lost, pad_line;
    logic [8:0]  wcnt;
    logic [17:0] fcnt;

    wire [15:0] pix_now = {4'h0, hi[7:4], hi[2:0], d_q[7], d_q[4:1]};   // R4 G4 B4

    always_ff @(posedge pclk) begin
        wr_en <= 1'b0;
        if (rst) begin
            byte_ph <= 1'b0; pix_ph <= 1'b0; sof_pending <= 1'b1; lost <= 1'b0; pad_line <= 1'b0;
            wcnt <= '0; fcnt <= '0;
        end else if (vs_q) begin                                      // between frames
            byte_ph <= 1'b0; pix_ph <= 1'b0; wcnt <= '0; pad_line <= 1'b0; sof_pending <= 1'b1;
            if (fcnt[3:0] != 4'd0) begin                              // align the word count to 16 for the writer
                if (!fifo_full) begin wr_en <= 1'b1; wr_data <= {1'b1, 1'b0, 32'd0}; fcnt <= fcnt + 18'd1; end
            end else begin fcnt <= '0; lost <= 1'b0; end
        end else begin
            if (pad_line) begin                                       // short line: fill with black words
                if (!fifo_full) begin
                    wr_en <= 1'b1; wr_data <= {lost, 1'b0, 32'd0}; fcnt <= fcnt + 18'd1;
                    if (wcnt == 9'd319) begin pad_line <= 1'b0; wcnt <= '0; end else wcnt <= wcnt + 9'd1;
                end else lost <= 1'b1;
            end else if (href_q) begin
                if (wcnt < 9'd320) begin
                    if (!byte_ph) begin hi <= d_q; byte_ph <= 1'b1; end
                    else begin
                        byte_ph <= 1'b0;
                        if (!pix_ph) begin pix0 <= pix_now; pix_ph <= 1'b1; end
                        else begin
                            pix_ph <= 1'b0;
                            if (!fifo_full) begin
                                wr_en <= 1'b1; wr_data <= {lost, sof_pending, pix_now, pix0};
                                sof_pending <= 1'b0; fcnt <= fcnt + 18'd1; wcnt <= wcnt + 9'd1;
                            end else lost <= 1'b1;
                        end
                    end
                end
            end else begin                                            // href low
                byte_ph <= 1'b0; pix_ph <= 1'b0;
                if (href_p) begin                                     // line just ended
                    if (wcnt != 9'd0 && wcnt < 9'd320) pad_line <= 1'b1; else wcnt <= '0;
                end
            end
        end
    end
endmodule