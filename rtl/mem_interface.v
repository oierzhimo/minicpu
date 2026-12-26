// mem_interface.v
module mem_interface (
    input  wire [31:0] alu_result,
    input  wire [31:0] rd2,
    input  wire        mem_write,
    output wire [31:0] mem_address,
    output wire [31:0] mem_write_data,
    output wire        mem_write_enable,
    output wire [3:0]  mem_byte_enable
);
    assign mem_address      = alu_result;
    assign mem_write_data   = rd2;
    assign mem_write_enable = mem_write;
    assign mem_byte_enable  = 4'b1111;
endmodule
