//////////////////////////////////////////////////////////////////////////////////
// 文件名: regfile.v
// 模块名: 寄存器堆 (Register File)
// 功能: 提供32个通用寄存器(R0-R31)和HI/LO特殊寄存器的存储和访问
//      支持两个读端口和一个写端口，实现MIPS架构的寄存器功能
//
// 改动说明：
// 1. 新增HI/LO特殊寄存器
//    目的：支持MIPS指令集中的乘法和除法运算结果存储
//    改动：添加独立的HI和LO 32位寄存器，支持独立的读写操作
//         HI寄存器存储乘法高32位或除法余数
//         LO寄存器存储乘法低32位或除法商
//
// 2. 新增HI/LO读写接口
//    目的：支持MFHI/MFLO/MTHI/MTLO指令
//    改动：添加hi_r/hi_we/hi_data, lo_r/lo_we/lo_data接口
//         hilo_data输出根据读使能选择HI或LO寄存器的数据
//
// 3. 保持通用寄存器功能不变
//    目的：维持与原有代码的兼容性
//    改动：通用寄存器部分保持原有设计，R0($zero)始终为0
//////////////////////////////////////////////////////////////////////////////////

`include "defines.vh"

module regfile(
    input wire clk,               // 系统时钟

    // 读端口1
    input wire [4:0] raddr1,      // 读地址1 (5位，对应32个寄存器)
    output wire [31:0] rdata1,    // 读数据1 (32位)

    // 读端口2
    input wire [4:0] raddr2,      // 读地址2 (5位，对应32个寄存器)
    output wire [31:0] rdata2,    // 读数据2 (32位)

    // 写端口
    input wire we,                // 写使能信号
    input wire [4:0] waddr,       // 写地址 (5位)
    input wire [31:0] wdata,      // 写数据 (32位)

    // HI/LO特殊寄存器接口 (新增，用于乘法和除法运算)
    input wire hi_r,              // HI寄存器读使能
    input wire hi_we,             // HI寄存器写使能
    input wire [31:0] hi_data,    // HI寄存器写数据
    input wire lo_r,              // LO寄存器读使能
    input wire lo_we,             // LO寄存器写使能
    input wire [31:0] lo_data,    // LO寄存器写数据
    output wire [31:0] hilo_data  // HI/LO寄存器读数据输出
);
    //////////////////////////////////////////////////////////////////////////////////
    // HI/LO 特殊寄存器实现
    // 用于存储乘法和除法运算的结果
    //////////////////////////////////////////////////////////////////////////////////

    reg  [31:0] hi_o;             // HI寄存器：存储乘法高32位或除法余数
    reg  [31:0] lo_o;             // LO寄存器：存储乘法低32位或除法商

    // HI寄存器写逻辑
    always @ (posedge clk) begin
        if (hi_we) begin
            hi_o <= hi_data;      // 写使能时更新HI寄存器
        end
    end

    // LO寄存器写逻辑
    always @ (posedge clk) begin
        if (lo_we) begin
            lo_o <= lo_data;      // 写使能时更新LO寄存器
        end
    end

    // HI/LO寄存器读逻辑
    // 根据读使能信号选择输出HI或LO寄存器的值
    assign hilo_data = (hi_r) ? hi_o      // 读取HI寄存器
                      : (lo_r) ? lo_o     // 读取LO寄存器
                      : 32'b0;            // 默认输出0


    //////////////////////////////////////////////////////////////////////////////////
    // 通用寄存器堆实现 (32个32位寄存器)
    // R0($zero)始终为0，其他寄存器R1-R31可读写
    //////////////////////////////////////////////////////////////////////////////////

    reg [31:0] reg_array [31:0];          // 32个32位通用寄存器数组

    // 通用寄存器写逻辑
    // 注意：R0($zero)寄存器始终保持为0，不能被写入
    always @ (posedge clk) begin
        if (we && waddr != 5'b0) begin     // 写使能且不是R0寄存器
            reg_array[waddr] <= wdata;    // 写入数据到指定寄存器
        end
    end

    // 读端口1：从寄存器堆读取数据
    // R0寄存器始终返回0
    assign rdata1 = (raddr1 == 5'b0) ? 32'b0 : reg_array[raddr1];

    // 读端口2：从寄存器堆读取数据
    // R0寄存器始终返回0
    assign rdata2 = (raddr2 == 5'b0) ? 32'b0 : reg_array[raddr2];
endmodule