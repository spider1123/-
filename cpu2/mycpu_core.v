//////////////////////////////////////////////////////////////////////////////////
// 文件名: mycpu_core.v
// 模块名: CPU核心模块 (MyCPU Core)
// 功能: 五级流水线MIPS CPU的核心模块，集成所有流水线阶段
//      实现指令取指、译码、执行、访存、写回的完整流水线
//
// 改动说明：
// 1. 新增数据转发总线连接
//    目的：建立完整的转发网络，实现数据冒险的硬件解决
//    改动：在各流水线阶段间添加转发总线连接：
//    - ex_to_id: 执行阶段向译码阶段转发
//    - mem_to_id: 访存阶段向译码阶段转发
//    - wb_to_id: 写回阶段向译码阶段转发
//    - hilo_ex_to_id: 执行阶段HI/LO数据转发
//
// 2. 新增流水线暂停控制连接
//    目的：集成流水线暂停机制，处理无法转发的数据冒险
//    改动：
//    - 连接CTRL模块的暂停请求输入和输出
//    - stallreq_from_id: 译码阶段暂停请求
//    - stallreq_from_ex: 执行阶段暂停请求
//    - stall: 全局流水线暂停控制信号
//
// 3. 扩展各阶段接口
//    目的：支持新增的控制信号传递
//    改动：为各流水线阶段添加新的接口信号，包括Load指令检测、
//         HI/LO寄存器访问等功能
//////////////////////////////////////////////////////////////////////////////////

`include "lib/defines.vh"

module mycpu_core(
    // 系统时钟和复位
    input wire clk,                    // 系统时钟
    input wire rst,                    // 复位信号，低电平有效
    input wire [5:0] int,              // 中断信号 (保留，暂时未使用)

    // 指令存储器接口
    output wire inst_sram_en,          // 指令存储器使能
    output wire [3:0] inst_sram_wen,   // 指令存储器写使能
    output wire [31:0] inst_sram_addr, // 指令存储器地址
    output wire [31:0] inst_sram_wdata,// 指令存储器写数据
    input wire [31:0] inst_sram_rdata, // 指令存储器读数据

    // 数据存储器接口
    output wire data_sram_en,          // 数据存储器使能
    output wire [3:0] data_sram_wen,   // 数据存储器写使能
    output wire [31:0] data_sram_addr, // 数据存储器地址
    output wire [31:0] data_sram_wdata,// 数据存储器写数据
    input wire [31:0] data_sram_rdata, // 数据存储器读数据

    // 调试接口：用于外部观察CPU执行状态
    output wire [31:0] debug_wb_pc,       // 调试：写回阶段指令PC
    output wire [3:0] debug_wb_rf_wen,    // 调试：寄存器写使能
    output wire [4:0] debug_wb_rf_wnum,   // 调试：寄存器写地址
    output wire [31:0] debug_wb_rf_wdata  // 调试：寄存器写数据
);
    //////////////////////////////////////////////////////////////////////////////////
    // 流水线各阶段之间的数据总线和控制信号
    //////////////////////////////////////////////////////////////////////////////////

    // 流水线阶段间数据传递总线
    wire [`IF_TO_ID_WD-1:0] if_to_id_bus;    // 取指到译码阶段数据总线
    wire [`ID_TO_EX_WD-1:0] id_to_ex_bus;    // 译码到执行阶段数据总线
    wire [`EX_TO_MEM_WD-1:0] ex_to_mem_bus;  // 执行到访存阶段数据总线
    wire [`MEM_TO_WB_WD-1:0] mem_to_wb_bus;  // 访存到写回阶段数据总线

    // 数据转发总线 (新增，用于解决数据冒险)
    wire [37:0] ex_to_id;     // 执行阶段到译码阶段数据转发
    wire [37:0] mem_to_id;    // 访存阶段到译码阶段数据转发
    wire [37:0] wb_to_id;     // 写回阶段到译码阶段数据转发

    // 分支和控制信号
    wire [`BR_WD-1:0] br_bus;               // 分支控制总线
    wire [`WB_TO_RF_WD-1:0] wb_to_rf_bus;    // 写回到寄存器堆数据总线
    wire [`StallBus-1:0] stall;             // 流水线暂停控制总线

    // 流水线暂停请求信号 (新增)
    wire stallreq_from_id;    // 译码阶段暂停请求
    wire stallreq_from_ex;    // 执行阶段暂停请求
    wire ex_is_load;          // 执行阶段是否为Load指令

    // HI/LO寄存器数据转发 (新增)
    wire [65:0] hilo_ex_to_id; // 执行阶段HI/LO寄存器数据转发

    //////////////////////////////////////////////////////////////////////////////////
    // 流水线阶段实例化
    //////////////////////////////////////////////////////////////////////////////////

    // 取指阶段 (Instruction Fetch) 实例化
    // 功能：从指令存储器取指令，计算下一条指令地址，处理分支跳转
    IF u_IF(
    	.clk             (clk             ),  // 系统时钟
        .rst             (rst             ),  // 复位信号
        .stall           (stall           ),  // 流水线暂停控制
        .br_bus          (br_bus          ),  // 分支控制总线输入
        .if_to_id_bus    (if_to_id_bus    ),  // 输出到译码阶段的数据总线
        .inst_sram_en    (inst_sram_en    ),  // 指令存储器使能输出
        .inst_sram_wen   (inst_sram_wen   ),  // 指令存储器写使能输出
        .inst_sram_addr  (inst_sram_addr  ),  // 指令存储器地址输出
        .inst_sram_wdata (inst_sram_wdata )   // 指令存储器写数据输出
    );
    

    // 译码阶段 (Instruction Decode) 实例化
    // 功能：对指令进行译码，生成控制信号，读取寄存器，处理分支条件，数据冒险检测
    ID u_ID(
    	.clk             (clk             ),  // 系统时钟
        .rst             (rst             ),  // 复位信号
        .stall           (stall           ),  // 流水线暂停控制
        .ex_is_load      (ex_is_load      ),  // 执行阶段Load指令标志 (用于数据冒险检测)
        .stallreq        (stallreq        ),  // 暂停请求输出 (兼容旧接口)
        .if_to_id_bus    (if_to_id_bus    ),  // 取指阶段输入数据总线
        .inst_sram_rdata (inst_sram_rdata ),  // 指令存储器读数据
        .wb_to_rf_bus    (wb_to_rf_bus    ),  // 写回阶段到寄存器堆数据总线
        .ex_to_id        (ex_to_id        ),  // 执行阶段数据转发输入
        .mem_to_id       (mem_to_id       ),  // 访存阶段数据转发输入
        .wb_to_id        (wb_to_id        ),  // 写回阶段数据转发输入
        .hilo_ex_to_id   (hilo_ex_to_id   ),  // 执行阶段HI/LO寄存器数据转发
        .id_to_ex_bus    (id_to_ex_bus    ),  // 输出到执行阶段的数据总线
        .br_bus          (br_bus          ),  // 分支控制总线输出
        .stallreq_from_id(stallreq_from_id)   // 译码阶段暂停请求输出
    );

    // 执行阶段 (Execution) 实例化
    // 功能：执行ALU运算、移位运算、乘法、除法，计算存储器访问地址
    EX u_EX(
    	.clk             (clk             ),  // 系统时钟
        .rst             (rst             ),  // 复位信号
        .stall           (stall           ),  // 流水线暂停控制
        .id_to_ex_bus    (id_to_ex_bus    ),  // 译码阶段输入数据总线
        .ex_to_mem_bus   (ex_to_mem_bus   ),  // 输出到访存阶段的数据总线
        .data_sram_en    (data_sram_en    ),  // 数据存储器使能输出
        .data_sram_wen   (data_sram_wen   ),  // 数据存储器写使能输出
        .data_sram_addr  (data_sram_addr  ),  // 数据存储器地址输出
        .ex_to_id        (ex_to_id        ),  // 执行阶段数据转发输出
        .data_sram_wdata (data_sram_wdata ),  // 数据存储器写数据输出
        .stallreq_from_ex(stallreq_from_ex),  // 执行阶段暂停请求输出
        .ex_is_load      (ex_is_load      ),  // Load指令标志输出
        .hilo_ex_to_id   (hilo_ex_to_id   )   // HI/LO寄存器数据转发输出
    );

    // 访存阶段 (Memory Access) 实例化
    // 功能：从数据存储器读取数据，进行数据格式化和符号扩展
    MEM u_MEM(
    	.clk             (clk             ),  // 系统时钟
        .rst             (rst             ),  // 复位信号
        .stall           (stall           ),  // 流水线暂停控制
        .ex_to_mem_bus   (ex_to_mem_bus   ),  // 执行阶段输入数据总线
        .data_sram_rdata (data_sram_rdata ),  // 数据存储器读数据输入
        .mem_to_id       (mem_to_id       ),  // 访存阶段数据转发输出
        .mem_to_wb_bus   (mem_to_wb_bus   )   // 输出到写回阶段的数据总线
    );

    // 写回阶段 (Write Back) 实例化
    // 功能：将计算结果写回寄存器堆，提供调试信息
    WB u_WB(
    	.clk               (clk               ),  // 系统时钟
        .rst               (rst               ),  // 复位信号
        .stall             (stall             ),  // 流水线暂停控制
        .mem_to_wb_bus     (mem_to_wb_bus     ),  // 访存阶段输入数据总线
        .wb_to_rf_bus      (wb_to_rf_bus      ),  // 输出到寄存器堆的数据总线
        .wb_to_id          (wb_to_id          ),  // 写回阶段数据转发输出
        .debug_wb_pc       (debug_wb_pc       ),  // 调试：指令PC输出
        .debug_wb_rf_wen   (debug_wb_rf_wen   ),  // 调试：寄存器写使能输出
        .debug_wb_rf_wnum  (debug_wb_rf_wnum  ),  // 调试：寄存器写地址输出
        .debug_wb_rf_wdata (debug_wb_rf_wdata )   // 调试：寄存器写数据输出
    );

    // 流水线控制模块 (Control) 实例化
    // 功能：根据各阶段暂停请求生成全局流水线暂停控制信号
    CTRL u_CTRL(
    	.rst               (rst               ),  // 复位信号
        .stallreq_from_ex  (stallreq_from_ex  ),  // 执行阶段暂停请求输入
        .stallreq_from_id  (stallreq_from_id  ),  // 译码阶段暂停请求输入
        .stall             (stall             )   // 流水线暂停控制总线输出
    );
    
endmodule