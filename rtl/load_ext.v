module load_ext (
    input  [31:0] mem_read_data,
    input  [1:0]  addr_lo,     // = alu_result[1:0] = mem_address[1:0]
    input  [2:0]  funct3,      // 000 LB / 001 LH / 010 LW / 100 LBU / 101 LHU
    output reg [31:0] load_data
);
    wire [31:0] shifted = mem_read_data >> {addr_lo, 3'b000};  // >> 8*addr_lo
    wire [7:0]  b = shifted[7:0];
    wire [15:0] h = addr_lo[1] ? mem_read_data[31:16] : mem_read_data[15:0];
    always @(*) case (funct3)
        3'b000: load_data = {{24{b[7]}}, b};    // LB  符号扩展
        3'b001: load_data = {{16{h[15]}}, h};   // LH  符号扩展
        3'b010: load_data = mem_read_data;      // LW
        3'b100: load_data = {24'b0, b};         // LBU 零扩展
        3'b101: load_data = {16'b0, h};         // LHU 零扩展
        default: load_data = mem_read_data;
    endcase
endmodule
