# AXI 非对齐传输转对齐传输互联（axi_unalign_to_align）

AXI4 互联转换器：从 AXI Slave 接口接收主机的**非对齐 INCR 突发**（起始字节地址不是数据总线宽度对齐），转换为**地址对齐 + 字节流对齐**的 AXI4 INCR 事务，经 AXI Master 接口发给下游从设备。

## 功能特性

- **转换语义**：地址向下取整到 W 字节边界；目标侧每拍数据从低字节连续排列，WSTRB 规整（首拍高 (W-off) 字节有效、中间拍全 1、尾拍低 off 字节有效）
- **突发长度 +1**：非对齐时目标 ALEN = 源 ALEN + 1（源最后一拍的高 off 字节跨入目标新增尾拍）
- **对齐直通**：off=0 时无重排、长度不变（经 1 级输出流水）
- **读写通道**：AW/W/B + AR/R 全通道转换，读写独立单事务在途，ID 透传
- **参数化**：DATA_WIDTH（默认 64）/ ADDR_WIDTH / ID_WIDTH / USER_WIDTH
- **可综合**：纯 SystemVerilog，单时钟域异步复位，无工艺原语
- **完整验证**：iverilog 全场景仿真 ALL PASS + 独立 VCD 分析脚本双重校验

## 目录结构

```
AXI_unalign_to_align/
├── README.md
├── rtl/
│   └── axi_unalign_to_align.sv          # RTL（~330 行，单模块）
├── sim/
│   ├── tb_axi_unalign_to_align.sv       # 测试平台（简单语法，~490 行）
│   ├── check_vcd.py                     # VCD 独立分析脚本（Python 标准库）
│   └── tb_axi_unalign_to_align.out      # 编译产物
├── doc/
│   ├── rtl/                             # RTL 阶段文档（需求/设计/语法/审查/追踪/最终）
│   └── sim/                             # TB 阶段文档（需求/方案/语法/审查/追踪/验证/最终）
└── tb_axi_unalign_to_align.vcd          # 仿真波形
```

## 参数

| 参数 | 默认值 | 范围 | 说明 |
|------|--------|------|------|
| DATA_WIDTH | 64 | 8~1024，8 的倍数 | 数据总线位宽 |
| ADDR_WIDTH | 32 | 8~64 | 地址位宽 |
| ID_WIDTH | 4 | 1~16 | AXI ID 位宽 |
| USER_WIDTH | 1 | 0~64 | USER 信号位宽（透传） |

## 转换原理（W = 字节数，off = 首地址低 log2W 位）

写方向（源拍 i 握手 → 锁存目标拍 i → 下一拍交付）：

```
目标拍数据 = (源当前拍 << off*8) | (源上一拍 >> (W-off)*8)
目标拍WSTRB = (源当前拍WSTRB << off) | (源上一拍WSTRB >> (W-off))
```

读方向（目标拍 i 握手时输出源拍 i-1，延迟 1 拍）：

```
源拍数据 = (目标上一拍 >> off*8) | (目标当前拍 << (W-off)*8)
```

## 验证

```
# 编译 + 仿真
iverilog -g2012 -o sim/tb_axi_unalign_to_align.out -s tb_axi_unalign_to_align \
    rtl/axi_unalign_to_align.sv sim/tb_axi_unalign_to_align.sv
vvp sim/tb_axi_unalign_to_align.out          # 期望 ALL PASS

# 独立 VCD 校验
python sim/check_vcd.py tb_axi_unalign_to_align.vcd   # 期望 ALL PASS（退出码 0）
```

**覆盖场景**：对齐写/读直通、非对齐写/读（off=1/2/3/5/7）、连续混合事务（跨事务隔离）、写/读背压、ID/USER 透传。结果：**ALL PASS**（14 写事务 + 11 读事务全通过）。

## 已知局限

- 单事务在途（B/R 返回前不接受新 AW/AR）
- 仅支持 INCR 突发（FIXED/WRAP 不检测，由激励保证）
- ALEN=255 且非对齐时长度 +1 溢出（不支持）
- 读通道非对齐时数据 +1 拍延迟；写通道输出流水 +1 拍延迟

详见 [问题追踪](doc/rtl/问题追踪_axi_unalign_to_align.md) 与 [设计方案](doc/rtl/设计方案_axi_unalign_to_align.md)。
