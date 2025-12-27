//////////////////////////////////////////////////////////////////////////////////
// 文件名: mycpu_top.v
// 模块名: CPU顶层模块 (MyCPU Top)
// 功能: CPU的顶层封装模块，集成CPU核心和内存管理单元(MMU)
//      提供外部接口，进行地址转换和信号适配
//////////////////////////////////////////////////////////////////////////////////

`include "lib/defines.vh"

module mycpu_top(
    // 系统时钟和复位
    input wire clk,                    // 系统时钟
    input wire resetn,                 // 复位信号，高电平有效 (与CPU核心相反)
    input wire [5:0] ext_int,          // 外部中断信号

    // 指令存储器接口
    output wire inst_sram_en,          // 指令存储器使能
    output wire [3:0] inst_sram_wen,   // 指令存储器写使能
    output wire [31:0] inst_sram_addr, // 指令存储器地址 (经过MMU转换)
    output wire [31:0] inst_sram_wdata,// 指令存储器写数据
    input wire [31:0] inst_sram_rdata, // 指令存储器读数据

    // 数据存储器接口
    output wire data_sram_en,          // 数据存储器使能
    output wire [3:0] data_sram_wen,   // 数据存储器写使能
    output wire [31:0] data_sram_addr, // 数据存储器地址 (经过MMU转换)
    output wire [31:0] data_sram_wdata,// 数据存储器写数据
    input wire [31:0] data_sram_rdata, // 数据存储器读数据

    // 调试接口：用于外部观察CPU执行状态
    output wire [31:0] debug_wb_pc,       // 调试：写回阶段指令PC
    output wire [3:0] debug_wb_rf_wen,    // 调试：寄存器写使能
    output wire [4:0] debug_wb_rf_wnum,   // 调试：寄存器写地址
    output wire [31:0] debug_wb_rf_wdata  // 调试：寄存器写数据
);

    //////////////////////////////////////////////////////////////////////////////////
    // 内部信号定义和模块实例化
    //////////////////////////////////////////////////////////////////////////////////

    // 虚拟地址：CPU核心输出的地址（未经MMU转换）
    wire [31:0] inst_sram_addr_v, data_sram_addr_v;

    // CPU核心实例化
    // 这是整个CPU的主体，包含五级流水线的所有逻辑
    mycpu_core u_mycpu_core(
    	.clk               (clk               ),  // 系统时钟
        .rst               (~resetn           ),  // 复位信号转换 (高电平->低电平)
        .int               (ext_int           ),  // 中断信号输入
        .inst_sram_en      (inst_sram_en      ),  // 指令存储器使能输出
        .inst_sram_wen     (inst_sram_wen     ),  // 指令存储器写使能输出
        .inst_sram_addr    (inst_sram_addr_v  ),  // 指令存储器虚拟地址输出
        .inst_sram_wdata   (inst_sram_wdata   ),  // 指令存储器写数据输出
        .inst_sram_rdata   (inst_sram_rdata   ),  // 指令存储器读数据输入
        .data_sram_en      (data_sram_en      ),  // 数据存储器使能输出
        .data_sram_wen     (data_sram_wen     ),  // 数据存储器写使能输出
        .data_sram_addr    (data_sram_addr_v  ),  // 数据存储器虚拟地址输出
        .data_sram_wdata   (data_sram_wdata   ),  // 数据存储器写数据输出
        .data_sram_rdata   (data_sram_rdata   ),  // 数据存储器读数据输入
        .debug_wb_pc       (debug_wb_pc       ),  // 调试：指令PC输出
        .debug_wb_rf_wen   (debug_wb_rf_wen   ),  // 调试：寄存器写使能输出
        .debug_wb_rf_wnum  (debug_wb_rf_wnum  ),  // 调试：寄存器写地址输出
        .debug_wb_rf_wdata (debug_wb_rf_wdata )   // 调试：寄存器写数据输出
    );

    // 内存管理单元 (Memory Management Unit) 实例化
    // 功能：将CPU核心输出的虚拟地址转换为物理地址
    // 在这个简化实现中，MMU可能只是进行简单的地址映射或直通

    // 指令地址MMU：转换指令存储器地址
    mmu u0_mmu(
    	.addr_i (inst_sram_addr_v ),  // 输入：指令存储器虚拟地址
        .addr_o (inst_sram_addr   )   // 输出：指令存储器物理地址
    );

    // 数据地址MMU：转换数据存储器地址
    mmu u1_mmu(
    	.addr_i (data_sram_addr_v ),  // 输入：数据存储器虚拟地址
        .addr_o (data_sram_addr   )   // 输出：数据存储器物理地址
    );
    
    
    
    
endmodule 