`timescale 1ns / 1ps
// Reads NIMG consecutive 640x480 images from raw SD blocks (SECT_PER_IMG = 1200 blocks each, starting at
// BASE_SECTOR) and streams them as 32-bit words {pixel1[15:0], pixel0[15:0]} (pixel = 0000RRRR GGGGBBBB)
// to a FIFO. 25 MHz clock. Handshake with the SD controller is the same as the lab's sdcard_init.
module sd_image_loader #(
    parameter int          NIMG         = 10,
    parameter int          SECT_PER_IMG = 1200,
    parameter logic [31:0] BASE_SECTOR  = 32'd0,
    parameter bit          SDHC         = 1'b1     // must match CARD_TYPE_G in SDCard.vhd
)(
    input  logic        clk,
    input  logic        rst,
    output logic        push_en,
    output logic [31:0] push_data,
    input  logic        full,
    output logic        done,
    output logic        error,
    output logic        sd_cs_n, sd_sclk, sd_mosi,
    input  logic        sd_miso
);
    localparam int TOTAL = NIMG * SECT_PER_IMG;

    logic        sd_rd, sd_cont, sd_busy, sd_rdy, sd_next;
    logic [31:0] sd_addr;
    logic [7:0]  sd_data;
    logic [15:0] sd_err;

    SdCardCtrl m_sdcard (
        .clk_i(clk), .reset_i(rst),
        .rd_i(sd_rd), .wr_i(1'b0), .continue_i(sd_cont),
        .addr_i(sd_addr), .data_i(8'h00), .data_o(sd_data),
        .busy_o(sd_busy), .hndShk_o(sd_rdy), .hndShk_i(sd_next),
        .error_o(sd_err),
        .cs_bo(sd_cs_n), .sclk_o(sd_sclk), .mosi_o(sd_mosi), .miso_i(sd_miso)
    );

    typedef enum logic [3:0] {S_INIT, S_READBLK, S_HI_WAIT, S_HI_ACK, S_LO_WAIT, S_LO_ACK, S_PIX, S_DONE, S_ERROR} state_t;
    state_t      state;
    logic [13:0] blk;                 // blocks started so far
    logic [7:0]  hi_byte, lo_byte;
    logic [15:0] pix0;
    logic        phase;               // 0: first pixel of a pair, 1: second
    logic        rd_q;                // read command was presented last cycle
    logic [16:0] init_wait;           // settle time after reset before trusting sd_busy
    assign sd_next   = (state == S_HI_ACK) || (state == S_LO_ACK);
    assign sd_rd     = (state == S_READBLK) && (blk != TOTAL[13:0]) && !sd_busy;   // only ask while idle
    assign sd_cont   = (blk != 14'd0);                     // first block: explicit address, then continue
    assign sd_addr   = SDHC ? BASE_SECTOR : (BASE_SECTOR << 9);
    assign push_en   = (state == S_PIX) && phase && !full;
    assign push_data = {4'b0, hi_byte[3:0], lo_byte, pix0};
    assign done      = (state == S_DONE);
    assign error     = (state == S_ERROR);

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= S_INIT; blk <= '0; phase <= 1'b0; rd_q <= 1'b0; init_wait <= '0;
            hi_byte <= '0; lo_byte <= '0; pix0 <= '0;
        end else begin
            rd_q <= sd_rd;
            if (!init_wait[16]) init_wait <= init_wait + 17'd1;
            case (state)
                S_INIT: if (init_wait[16]) begin             // ~5 ms after reset the controller is surely initializing
                    if (!sd_busy && sd_err != 16'h0000) state <= S_ERROR;
                    else if (!sd_busy)                  state <= S_READBLK;
                end
                S_READBLK: begin
                    if (blk == TOTAL[13:0] && !sd_busy)  state <= S_DONE;
                    else if (sd_err != 16'h0000)         state <= S_ERROR;
                    else if (rd_q && sd_busy) begin blk <= blk + 14'd1; state <= S_HI_WAIT; end   // our read started
                end
                S_HI_WAIT: begin
                    if (sd_err != 16'h0000) state <= S_ERROR;
                    else if (!sd_busy)      state <= S_READBLK;       // block finished
                    else if (sd_rdy) begin hi_byte <= sd_data; state <= S_HI_ACK; end
                end
                S_HI_ACK:  if (!sd_rdy) state <= S_LO_WAIT;
                S_LO_WAIT: if (sd_rdy) begin lo_byte <= sd_data; state <= S_LO_ACK; end
                S_LO_ACK:  if (!sd_rdy) state <= S_PIX;
                S_PIX: begin
                    if (!phase) begin pix0 <= {4'b0, hi_byte[3:0], lo_byte}; phase <= 1'b1; state <= S_HI_WAIT; end
                    else if (!full) begin phase <= 1'b0; state <= S_HI_WAIT; end    // push_en fires this cycle
                end
                default: ;
            endcase
        end
    end
endmodule