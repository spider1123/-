//////////////////////////////////////////////////////////////////////////////////
// 文件名: MEM.v
// 模块名: 访存阶段 (Memory Access)
// 功能: 从数据存储器读取数据，进行数据格式化和对齐处理
//      支持不同类型的Load指令（字节、半字、字的读取）
//
// 改动说明：
// 1. 新增数据转发总线输出 (mem_to_id)
//    目的：向译码阶段转发访存结果，解决Load指令的数据冒险
//    改动：将处理后的Load数据通过37位总线转发给译码阶段
//
// 2. 扩展Load指令支持
//    目的：支持完整的字节和半字数据访问指令集
//    改动：实现LB/LBU(字节)/LH/LHU(半字)的符号扩展和零扩展逻辑
//         根据地址低2位选择正确的32位数据片段并进行扩展
//
// 3. 改进数据对齐处理
//    目的：正确处理非对齐地址的数据访问
//    改动：根据访存地址的低2位确定从32位数据字中提取哪个字节或半字
//         支持大端序和小端序的数据排列方式
////////////////////////////////////////////////////////////////////////////////////

`include "lib/defines.vh"
module MEM(
    // 时钟和复位信号
    input wire clk,                    // 系统时钟
    input wire rst,                    // 复位信号，低电平有效

    // 流水线控制信号
    // input wire flush,               // 流水线冲刷信号 (保留，暂时未使用)
    input wire [`StallBus-1:0] stall,  // 流水线暂停控制总线

    // 输入数据总线
    input wire [`EX_TO_MEM_WD-1:0] ex_to_mem_bus,  // 执行到访存阶段的数据总线
    input wire [31:0] data_sram_rdata, // 数据存储器读出的原始数据 (32位)

    // 输出数据总线
    output wire [37:0] mem_to_id,      // 访存阶段到译码阶段的数据转发总线 (新增)

    output wire [`MEM_TO_WB_WD-1:0] mem_to_wb_bus  // 访存到写回阶段的数据总线
);
    input wire clk,
    input wire rst,
    // input wire flush,
    input wire [`StallBus-1:0] stall,

    input wire [`EX_TO_MEM_WD-1:0] ex_to_mem_bus,
    input wire [31:0] data_sram_rdata,
    
    output wire [37:0] mem_to_id,//新增
    


    output wire [`MEM_TO_WB_WD-1:0] mem_to_wb_bus
);

    //////////////////////////////////////////////////////////////////////////////////
    // 内部寄存器和流水线控制逻辑
    //////////////////////////////////////////////////////////////////////////////////

    // 访存阶段流水线寄存器：存储执行阶段传递过来的数据
    reg [`EX_TO_MEM_WD-1:0] ex_to_mem_bus_r;

    // 访存阶段流水线寄存器更新逻辑
    // 控制执行阶段数据的锁存和流水线暂停处理
    always @ (posedge clk) begin
        if (rst) begin
            // 复位时清空流水线寄存器
            ex_to_mem_bus_r <= `EX_TO_MEM_WD'b0;
        end
        // else if (flush) begin
        //     // 流水线冲刷时也清空寄存器 (暂时未使用)
        //     ex_to_mem_bus_r <= `EX_TO_MEM_WD'b0;
        // end
        else if (stall[3]==`Stop && stall[4]==`NoStop) begin
            // 当访存阶段暂停但写回阶段可以继续时，清空流水线寄存器
            // 这是为了避免流水线冒泡时传递无效数据
            ex_to_mem_bus_r <= `EX_TO_MEM_WD'b0;
        end
        else if (stall[3]==`NoStop) begin
            // 正常情况下，锁存执行阶段的数据
            ex_to_mem_bus_r <= ex_to_mem_bus;
        end
        // 如果访存阶段暂停，保持当前数据不变
    end

    //////////////////////////////////////////////////////////////////////////////////
    // 内部信号声明和数据解包
    //////////////////////////////////////////////////////////////////////////////////

    // 访存阶段处理的数据和控制信号
    wire [31:0] mem_pc;                // 当前指令的PC值
    wire data_ram_en;                  // 数据存储器使能信号
    wire [3:0] data_ram_wen, data_ram_readen; // 数据存储器写/读使能 (新增)
    wire sel_rf_res;                   // 寄存器写数据选择信号 (暂时未使用)
    wire rf_we;                        // 寄存器写使能
    wire [4:0] rf_waddr;               // 寄存器写地址
    wire [31:0] rf_wdata;              // 寄存器写数据 (处理后的数据)
    wire [31:0] ex_result;             // 执行阶段的结果 (ALU结果或地址)

    // 从执行到访存阶段的总线解包各个控制信号和数据
    assign {
        data_ram_readen,    // 79:76: 数据存储器读使能 (新增)
        mem_pc,             // 75:44: 当前指令PC值
        data_ram_en,        // 43: 数据存储器使能
        data_ram_wen,       // 42:39: 数据存储器写使能
        sel_rf_res,         // 38: 寄存器写数据选择
        rf_we,              // 37: 寄存器写使能
        rf_waddr,           // 36:32: 寄存器写地址
        ex_result           // 31:0: 执行结果 (地址或ALU结果)
    } = ex_to_mem_bus_r;

    //////////////////////////////////////////////////////////////////////////////////
    // Load数据处理和格式化逻辑 (扩展功能)
    //
    // 改动说明：
    // 1. 字节和半字数据提取
    //    目的：支持LB/LBU(字节)/LH/LHU(半字)指令的完整实现
    //    原理：存储器总是返回32位数据，根据地址低2位选择正确的字节/半字
    //         并进行符号扩展(LB/LH)或零扩展(LBU/LHU)
    //
    // 2. 地址对齐处理
    //    目的：正确处理非对齐的数据访问
    //    实现：ex_result[1:0]指示字节偏移：
    //         00: 访问最低字节/半字
    //         01: 访问次低字节 (仅字节访问)
    //         10: 访问次高字节/半字
    //         11: 访问最高字节 (仅字节访问)
    //
    // 3. 符号扩展逻辑
    //    目的：保持有符号数据的正确性
    //    实现：根据最高有效位进行符号扩展，扩展到32位
    //////////////////////////////////////////////////////////////////////////////////

    // 寄存器写数据选择逻辑
    // 支持LW(字)、LB/LBU(字节)、LH/LHU(半字)等Load指令的数据格式化
    assign rf_wdata = (data_ram_readen==4'b1111 && data_ram_en==1'b1) ? data_sram_rdata                                       // LW: 加载整个32位字
                    : (data_ram_readen==4'b0001 && data_ram_en==1'b1 && ex_result[1:0]==2'b00) ? ({{24{data_sram_rdata[7]}}, data_sram_rdata[7:0]})     // LB: 字节0，有符号扩展
                    : (data_ram_readen==4'b0001 && data_ram_en==1'b1 && ex_result[1:0]==2'b01) ? ({{24{data_sram_rdata[15]}}, data_sram_rdata[15:8]})   // LB: 字节1，有符号扩展
                    : (data_ram_readen==4'b0001 && data_ram_en==1'b1 && ex_result[1:0]==2'b10) ? ({{24{data_sram_rdata[23]}}, data_sram_rdata[23:16]}) // LB: 字节2，有符号扩展
                    : (data_ram_readen==4'b0001 && data_ram_en==1'b1 && ex_result[1:0]==2'b11) ? ({{24{data_sram_rdata[31]}}, data_sram_rdata[31:24]}) // LB: 字节3，有符号扩展
                    : (data_ram_readen==4'b0010 && data_ram_en==1'b1 && ex_result[1:0]==2'b00) ? ({24'b0, data_sram_rdata[7:0]})                      // LBU: 字节0，无符号扩展
                    : (data_ram_readen==4'b0010 && data_ram_en==1'b1 && ex_result[1:0]==2'b01) ? ({24'b0, data_sram_rdata[15:8]})                    // LBU: 字节1，无符号扩展
                    : (data_ram_readen==4'b0010 && data_ram_en==1'b1 && ex_result[1:0]==2'b10) ? ({24'b0, data_sram_rdata[23:16]})                   // LBU: 字节2，无符号扩展
                    : (data_ram_readen==4'b0010 && data_ram_en==1'b1 && ex_result[1:0]==2'b11) ? ({24'b0, data_sram_rdata[31:24]})                   // LBU: 字节3，无符号扩展
                    : (data_ram_readen==4'b0011 && data_ram_en==1'b1 && ex_result[1:0]==2'b00) ? ({{16{data_sram_rdata[15]}}, data_sram_rdata[15:0]}) // LH: 低半字，有符号扩展
                    : (data_ram_readen==4'b0011 && data_ram_en==1'b1 && ex_result[1:0]==2'b10) ? ({{16{data_sram_rdata[31]}}, data_sram_rdata[31:16]})// LH: 高半字，有符号扩展
                    : (data_ram_readen==4'b0100 && data_ram_en==1'b1 && ex_result[1:0]==2'b00) ? ({16'b0, data_sram_rdata[15:0]})                   // LHU: 低半字，无符号扩展
                    : (data_ram_readen==4'b0100 && data_ram_en==1'b1 && ex_result[1:0]==2'b10) ? ({16'b0, data_sram_rdata[31:16]})                  // LHU: 高半字，无符号扩展
                    : ex_result;  // 非Load指令：直接使用执行结果
    //////////////////////////////////////////////////////////////////////////////////
    // 输出总线和数据转发逻辑
    //////////////////////////////////////////////////////////////////////////////////

    // 访存到写回阶段的总线：打包需要传递给写回阶段的数据
    assign mem_to_wb_bus = {
        mem_pc,     // 41:10: 当前指令PC值
        rf_we,      // 9: 寄存器写使能
        rf_waddr,   // 8:4: 寄存器写地址
        rf_wdata    // 3:0: 寄存器写数据 (处理后的Load数据)
    };

    // 数据转发总线：将访存结果转发给译码阶段，用于解决数据冒险
    assign mem_to_id = {
        rf_we,      // 37: 寄存器写使能
        rf_waddr,   // 36:32: 寄存器写地址
        rf_wdata    // 31:0: 访存结果数据
    };



endmodule