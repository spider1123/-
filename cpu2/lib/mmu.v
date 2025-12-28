//////////////////////////////////////////////////////////////////////////////////
// 文件名: mmu.v
// 模块名: 内存管理单元 (Memory Management Unit)
// 功能: 实现MIPS地址空间映射，将虚拟地址转换为物理地址
//
// MIPS地址空间映射：
// - kuseg: 0x0000_0000 - 0x7FFF_FFFF (用户空间，未映射)
// - kseg0: 0x8000_0000 - 0x9FFF_FFFF (内核空间0，缓存映射)
// - kseg1: 0xA000_0000 - 0xBFFF_FFFF (内核空间1，未缓存映射)
// - kseg2: 0xC000_0000 - 0xFFFF_FFFF (内核空间2，未映射)
//
// 地址转换规则：
// - kseg0: 0x8000_XXXX -> 0x0000_XXXX (映射到物理地址低端)
// - kseg1: 0xA000_XXXX -> 0x0000_XXXX (直接映射，禁用缓存)
// - 其他: 保持不变 (直通)
//
// 在CPU中的应用：
// - 将CPU核心输出的虚拟地址转换为外部存储器可识别的物理地址
// - 简化实现：不考虑TLB和页表，只实现固定地址映射
//////////////////////////////////////////////////////////////////////////////////

`include "defines.vh"

module mmu (
    input wire[31:0] addr_i,      // 输入：虚拟地址 (32位)
    output wire [31:0] addr_o     // 输出：物理地址 (32位)
);
    //////////////////////////////////////////////////////////////////////////////////
    // 地址转换逻辑
    //////////////////////////////////////////////////////////////////////////////////

    wire [2:0] addr_head_i, addr_head_o;   // 地址高3位 (段选择)
    wire kseg0, kseg1, other_seg;          // 段类型标志

    // 提取虚拟地址的高3位，用于判断地址段
    assign addr_head_i = addr_i[31:29];

    // 判断地址所属段
    assign kseg0 = addr_head_i == 3'b100;      // 0x8000_0000 - 0x9FFF_FFFF
    assign kseg1 = addr_head_i == 3'b101;      // 0xA000_0000 - 0xBFFF_FFFF
    assign other_seg = ~kseg0 & ~kseg1;        // 其他段 (kuseg, kseg2)

    // 地址高3位转换：
    // kseg0: 3'b100 -> 3'b000 (映射到物理地址0x0000_XXXX)
    // kseg1: 3'b101 -> 3'b000 (映射到物理地址0x0000_XXXX)
    // other: 保持不变
    assign addr_head_o = {3{kseg0}} & 3'b000 |
                        {3{kseg1}} & 3'b000 |
                        {3{other_seg}} & addr_head_i;

    // 组合新的物理地址：转换后的高3位 + 原始的低29位
    assign addr_o = {addr_head_o, addr_i[28:0]};

endmodule