// result_mux.v —— ResultMux: 按 ResultSrc 三选一当写回数据

module result_mux (
    input  wire [31:0] alu_result,
    input  wire [31:0] mem_read_data,
    input  wire [31:0] pc_plus4,
    input  wire [1:0]  result_src,
    output reg  [31:0] wb_data
);
    always @(*) begin
        case (result_src)
            2'b00: wb_data = alu_result;     // R型、I型、addi... 的 ALU 结果
            2'b01: wb_data = mem_read_data;  // lw
            2'b10: wb_data = pc_plus4;       // jal 的返回地址
            default: wb_data = 32'd0;        // 不会用到，别生 lat    ch
        endcase
    end
endmodule
