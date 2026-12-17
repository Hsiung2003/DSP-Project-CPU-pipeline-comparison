// The cache holds address and write data stable throughout all four beats.
// Original HW2 RAM has combinational read and rising-edge write.
module line_adapter(
    input clk, input rst_n,
    input rd, input wr, input [31:4] line_addr,
    input [127:0] line_in, output [127:0] line_out, output ready,
    output wen, output [4:0] addr, output [31:0] wdata, input [31:0] rdata
);
    reg [1:0] beat;
    reg [95:0] buffer_q;
    assign addr = {line_addr[6:4], beat};
    assign wen = rst_n && wr;
    assign wdata = line_in[32*beat +: 32];
    assign ready = rst_n && (rd || wr) && beat == 2'd3;
    assign line_out = {rdata, buffer_q};
    always @(posedge clk) begin
        if (!rst_n) begin
            beat <= 0;
            buffer_q <= 0;
        end else if (rd || wr) begin
            if (rd && beat != 2'd3)
                buffer_q[32*beat +: 32] <= rdata;
            beat <= beat + 2'd1;
        end else beat <= 0;
    end
endmodule
