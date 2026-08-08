# 最终报告 — axi_unalign_to_align（RTL 阶段）

## 交付内容

| 文件 | 说明 |
|------|------|
| rtl/axi_unalign_to_align.sv | 单模块 RTL，322 行，可综合 SystemVerilog |
| doc/rtl/需求分析_axi_unalign_to_align.md | 需求文档（A0，已确认） |
| doc/rtl/设计方案_axi_unalign_to_align.md | 微架构设计（A1） |
| doc/rtl/语法解析_axi_unalign_to_align.md | 关键语法解析（A2） |
| doc/rtl/审查报告_axi_unalign_to_align.md | 审查循环记录（A3，2 轮通过） |
| doc/rtl/问题追踪_axi_unalign_to_align.md | 问题与局限清单（A4） |

## 验证状态

- iverilog -g2012 编译通过（`-tnull` 语法检查 + 回归验证）
- 2 轮审查循环通过（修复 2 个真 bug：B 死锁、跨事务首拍污染）
- A5 迭代：无需求变更，未触发

## 综合策略建议（vivado-synth）

### 设计特征对综合的影响

| 特征 | 综合处理 | 风险 |
|------|---------|------|
| 2 个小 FSM（binary 编码 4/2 状态） | FSM extraction auto 即可；状态全定义、无非法态路径 | 无 |
| 2×8 字节动态移位（桶形移位器，64 位） | LUT6 + MUXF7/F8 树实现，4 级逻辑 | 关键路径在移位器 + 握手组合，200MHz 目标充裕 |
| 无 RAM/DSP/长移位链 | 不触发 BRAM/SRL 推断 | 无 |
| 数据缓冲（w_prev/r_prev 共 128 位） | 普通 FF | 无 |

### 推荐综合流程

```tcl
set_param general.maxThreads 8
read_verilog -sv rtl/axi_unalign_to_align.sv
synth_design -top axi_unalign_to_align -part xc7a35ticsg324-1L \
             -directive default          ;# 首选 default；时序紧张时换 PerformanceOptimized
```

- **无需**特殊 directive/属性/资源限制：设计面积小（~150 FF / ~120 LUT）、无 BRAM/DSP、无长路径
- **无需** OOC / 增量综合（小模块，重综合成本低）
- 可选加固：FSM 无非法态（default 兜底已写），FSM_SAFE_STATE 非必需
- 约束建议（对应设计文档"时序约束要求"）：

```tcl
create_clock -period 5.0 [get_ports clk]                        ;# 200MHz
set_input_delay  -clock clk 1.0 [all_inputs]
set_output_delay -clock clk 1.0 [all_outputs]
```

### 若时序不收敛时的处置顺序

1. `-directive PerformanceOptimized`（逻辑级压缩）
2. 对 m_wdata/m_rdata 输出路径加流水寄存器（改动 A1 设计，需重新审查）——本设计目标 200MHz 预计无需此步

## 建议后续（非本阶段范围）

- TB 开发（Phase B）与仿真验证（Phase C）已在流程中
- 真实器件综合 + 时序报告核验（有 Vivado 环境时）
