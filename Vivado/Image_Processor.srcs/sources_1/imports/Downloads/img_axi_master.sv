`timescale 1ns / 1ps
// AXI4 master on the MIG clock (32-bit data).
//  write: drains the loader FIFO into DDR3 in 16-beat bursts, sequentially from IMG_BASE
//         (image n lives at IMG_BASE + n*614400); reports how many complete images are written.
//  read : on a line request, fetches 640 pixels (320 words, 20 bursts) of one image line and writes
//         them into line buffer (line % 3).
module img_axi_master #(
    parameter int          NIMG     = 10,
    parameter logic [31:0] IMG_BASE = 32'h8700_0000
)(
    input  logic        aclk, aresetn,
    // loader FIFO (read side)
    input  logic [31:0] fifo_data,
    input  logic [8:0]  fifo_level,
    output logic        fifo_rd,
    output logic [3:0]  imgs_done,
    // camera FIFO (read side): {junk, sof, word}; frames go to image slots NIMG..NIMG+2
    input  logic [33:0] cam_data,
    input  logic [8:0]  cam_level,
    output logic        cam_rd,
    output logic [1:0]  cam_last,       // most recently completed camera buffer (0..2)
    output logic        cam_valid,      // at least one complete frame stored
    input  logic [1:0]  cam_hold,       // buffer the display is using (3 = none), from the video domain
    // line fetch request (pulse, payload stable)
    input  logic        req,
    input  logic [8:0]  req_line,
    input  logic [3:0]  req_img,
    output logic        line_we,
    output logic [1:0]  line_buf,
    output logic [8:0]  line_waddr,
    output logic [31:0] line_wdata,
    // AXI4 master
    output logic [31:0] awaddr, output logic [7:0] awlen, output logic [2:0] awsize, output logic [1:0] awburst,
    output logic [0:0]  awlock, output logic [3:0] awcache, output logic [2:0] awprot, output logic [3:0] awqos,
    output logic        awvalid, input logic awready,
    output logic [31:0] wdata, output logic [3:0] wstrb, output logic wlast, output logic wvalid, input logic wready,
    input  logic [1:0]  bresp, input logic bvalid, output logic bready,
    output logic [31:0] araddr, output logic [7:0] arlen, output logic [2:0] arsize, output logic [1:0] arburst,
    output logic [0:0]  arlock, output logic [3:0] arcache, output logic [2:0] arprot, output logic [3:0] arqos,
    output logic        arvalid, input logic arready,
    input  logic [31:0] rdata, input logic [1:0] rresp, input logic rlast, input logic rvalid, output logic rready
);
    localparam int BURSTS_PER_IMG = 9600;           // 614400 bytes / 64
    localparam logic [31:0] IMG_BYTES = 32'd614400;

    assign awlen = 8'd15; assign awsize = 3'd2; assign awburst = 2'b01; assign awlock = 1'b0;
    assign awcache = 4'b0011; assign awprot = 3'b000; assign awqos = 4'b0000;
    assign arlen = 8'd15; assign arsize = 3'd2; assign arburst = 2'b01; assign arlock = 1'b0;
    assign arcache = 4'b0011; assign arprot = 3'b000; assign arqos = 4'b0000;
    assign wstrb = 4'hF;

    // ---------------- write path ----------------
    // Two sources: the camera FIFO (priority) and the SD loader FIFO.
    typedef enum logic [2:0] {W_IDLE, W_AW, W_DATA, W_RESP, W_DROP} wstate_t;
    wstate_t     ws;
    logic [31:0] waddr;
    logic [3:0]  beat;
    logic [13:0] burst_cnt;
    logic        src_cam;
    wire         all_done = (imgs_done == NIMG[3:0]);

    // camera frame tracking
    logic        cam_active, cam_bad;
    logic [13:0] cam_burst;                 // bursts written so far in the current frame
    logic [31:0] cam_addr;
    logic [1:0]  cam_cur;
    logic [1:0]  pick;
    always_comb begin
        pick = 2'd0;
        if (!(cam_valid && cam_last == 2'd0) && cam_hold != 2'd0) pick = 2'd0;
        else if (!(cam_valid && cam_last == 2'd1) && cam_hold != 2'd1) pick = 2'd1;
        else pick = 2'd2;
    end
    function automatic logic [31:0] cbase(input logic [1:0] b);
        return IMG_BASE + 32'(NIMG + int'(b)) * IMG_BYTES;
    endfunction

    wire cam_ready_burst = (cam_level >= 9'd16);
    wire cam_sof         = cam_data[32];
    wire cam_wr_ok       = cam_sof || (cam_active && cam_burst < 14'(BURSTS_PER_IMG));

    assign awaddr  = waddr;
    assign awvalid = (ws == W_AW);
    assign wvalid  = (ws == W_DATA);
    assign wdata   = src_cam ? cam_data[31:0] : fifo_data;
    assign wlast   = (beat == 4'd15);
    assign bready  = (ws == W_RESP);
    assign fifo_rd = (ws == W_DATA) && wready && !src_cam;
    assign cam_rd  = (((ws == W_DATA) && wready) || ws == W_DROP) && src_cam;

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            ws <= W_IDLE; waddr <= IMG_BASE; beat <= '0; burst_cnt <= '0; imgs_done <= '0; src_cam <= 1'b0;
            cam_active <= 1'b0; cam_bad <= 1'b0; cam_burst <= '0; cam_addr <= '0; cam_cur <= '0;
            cam_last <= '0; cam_valid <= 1'b0;
        end else case (ws)
            W_IDLE: begin
                beat <= 4'd0;
                if (cam_ready_burst) begin
                    src_cam <= 1'b1;
                    if (cam_sof) begin                       // new frame: choose a free buffer
                        cam_active <= 1'b1; cam_bad <= 1'b0; cam_burst <= '0;
                        cam_cur <= pick; waddr <= cbase(pick); cam_addr <= cbase(pick);
                        ws <= W_AW;
                    end else if (cam_wr_ok) begin
                        waddr <= cam_addr; ws <= W_AW;
                    end else ws <= W_DROP;                   // not in a frame / frame overrun: discard
                end else if (!all_done && fifo_level >= 9'd16) begin
                    src_cam <= 1'b0; waddr <= IMG_BASE + 32'(burst_cnt) * 32'd64 + 32'(imgs_done) * IMG_BYTES; ws <= W_AW;
                end
            end
            W_AW:   if (awready) begin ws <= W_DATA; beat <= 4'd0; end
            W_DATA: if (wready) begin
                        beat <= beat + 4'd1;
                        if (src_cam && cam_data[33]) cam_bad <= 1'b1;
                        if (beat == 4'd15) ws <= W_RESP;
                    end
            W_DROP: begin
                        beat <= beat + 4'd1;
                        if (beat == 4'd15) begin ws <= W_IDLE; beat <= 4'd0; end
                    end
            W_RESP: if (bvalid) begin
                        if (src_cam) begin
                            cam_addr  <= cam_addr + 32'd64;
                            cam_burst <= cam_burst + 14'd1;
                            if (cam_burst == 14'(BURSTS_PER_IMG - 1)) begin
                                cam_active <= 1'b0;
                                if (!cam_bad) begin cam_last <= cam_cur; cam_valid <= 1'b1; end
                            end
                        end else begin
                            if (burst_cnt == BURSTS_PER_IMG - 1) begin burst_cnt <= '0; imgs_done <= imgs_done + 4'd1; end
                            else burst_cnt <= burst_cnt + 14'd1;
                        end
                        ws <= W_IDLE;
                    end
            default: ws <= W_IDLE;
        endcase
    end

    // ---------------- read path ----------------
    // The request payload comes from the video clock domain (stable long before the strobe). It is captured
    // here first, and the address arithmetic is pipelined entirely in this clock domain.
    logic [31:0] raddr;
    logic [4:0]  ar_cnt;
    logic        ar_pend;
    logic [1:0]  rbuf;
    logic [8:0]  rw;
    logic [8:0]  line_q;
    logic [3:0]  img_q;
    logic [31:0] prod_img, prod_line;
    logic [1:0]  stage;                 // 0 idle, 1 products, 2 sum, 3 issue

    assign araddr  = raddr;
    assign arvalid = ar_pend;
    assign rready  = 1'b1;
    assign line_we    = rvalid;
    assign line_buf   = rbuf;
    assign line_waddr = rw;
    assign line_wdata = rdata;

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            ar_pend <= 1'b0; ar_cnt <= '0; raddr <= '0; rbuf <= '0; rw <= '0; stage <= 2'd0;
            line_q <= '0; img_q <= '0; prod_img <= '0; prod_line <= '0;
        end else begin
            if (req) begin
                line_q  <= req_line;
                img_q   <= req_img;
                ar_pend <= 1'b0;
                ar_cnt  <= '0;
                rw      <= '0;
                stage   <= 2'd1;
            end else begin
                case (stage)
                    2'd1: begin
                        prod_img  <= {28'd0, img_q} * IMG_BYTES;
                        prod_line <= {23'd0, line_q} * 32'd1280;
                        rbuf      <= 2'(line_q % 3);
                        stage     <= 2'd2;
                    end
                    2'd2: begin raddr <= IMG_BASE + prod_img + prod_line; stage <= 2'd3; end
                    2'd3: begin ar_pend <= 1'b1; stage <= 2'd0; end
                    default: ;
                endcase
                if (ar_pend && arready) begin
                    raddr  <= raddr + 32'd64;
                    ar_cnt <= ar_cnt + 5'd1;
                    if (ar_cnt == 5'd19) ar_pend <= 1'b0;
                end
                if (rvalid) rw <= rw + 9'd1;
            end
        end
    end
endmodule