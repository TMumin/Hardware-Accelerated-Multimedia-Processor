`timescale 1ns / 1ps
// Feeds the 3x3 window generators with the look-ahead pixel stream, primed so that the first column and the
// first rows are replicated instead of dropped.
//   drawX/drawY      : video position at t=0 (as before)
//   drawX_n/drawY_n  : look-ahead pixel coordinates to read from the image source (valid at t=0, data arrives t=1)
//   en_w / shift_w   : window write / shift enables, aligned with that data at t=1
// Per fed line: 1 "pre" sample (pixel 0, taken in the last clock of the previous line) + 639 samples = 640 en
// cycles, plus one shift-only cycle at the end (right-edge replication). Two extra priming lines (523, 524)
// carry image row 0 so that rows -1 and 0 both replicate row 0 at the top.
module window_feed (
    input  logic       clk,
    input  logic [9:0] drawX, drawY,
    output logic [9:0] drawX_n, drawY_n,
    output logic       en_w, shift_w
);
    wire       line_en  = (drawY >= 10'd523) || (drawY <= 10'd479);
    wire [9:0] nl       = (drawY == 10'd524) ? 10'd0 : drawY + 10'd1;
    wire       nline_en = (nl >= 10'd523) || (nl <= 10'd479);
    wire [9:0] L        = (drawX == 10'd799) ? nl : drawY;     // line the sample belongs to

    always_comb begin
        drawX_n = (drawX == 10'd799) ? 10'd0 : (drawX >= 10'd639) ? 10'd639 : drawX + 10'd1;
        if (L >= 10'd523)      drawY_n = 10'd0;                 // priming lines: row 0
        else if (L >= 10'd479) drawY_n = 10'd479;               // bottom row replicates itself
        else                   drawY_n = L + 10'd1;
    end

    wire en_n = ((drawX <= 10'd638) && line_en) || ((drawX == 10'd799) && nline_en);
    always_ff @(posedge clk) begin
        en_w    <= en_n;
        shift_w <= en_n || ((drawX == 10'd639) && line_en);
    end
endmodule
