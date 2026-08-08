# 测试需求分析 — axi_unalign_to_align（TB 阶段）

## 功能目标

验证 axi_unalign_to_align 将非对齐 INCR 传输转换为对齐传输的正确性，覆盖：非对齐写/读转换、对齐直通、数据字节重排正确性、突发长度 +1、背压处理、连续事务隔离。

## 测试需求（编号 + 优先级）

| 编号 | 需求 | 优先级 | 说明 |
|------|------|--------|------|
| TR-1 | 非对齐写转换数据正确 | P0 | 目标侧数据/WSTRB 与源语义一致（以从设备内存最终内容为准） |
| TR-2 | 非对齐读转换数据正确 | P0 | 返回数据与源地址语义一致 |
| TR-3 | 目标侧地址对齐 | P0 | M_AWADDR/M_ARADDR 低 log2W 位恒为 0（含 off=0 场景） |
| TR-4 | 目标侧突发长度 | P0 | 非对齐时 M_AWLEN = 源 ALEN+1；对齐时相等 |
| TR-5 | WLAST/RLAST 时序 | P0 | 目标 WLAST 在尾拍；读 RLAST 与源末拍对应 |
| TR-6 | 对齐传输直通 | P1 | off=0 数据/WSTRB/长度零修改 |
| TR-7 | 背压处理 | P1 | 下游 ready 拉低时 valid 保持、数据不丢不重 |
| TR-8 | 连续多事务隔离 | P1 | 前后事务不互相污染（回归 R-02 修复） |
| TR-9 | ID/USER 透传 | P1 | 各通道 ID/USER 与输入一致 |
| TR-10 | 单事务在途 | P2 | B/R 返回前不接受新 AW/AR（观测握手时序） |

## 非功能需求

- 语法：iverilog 兼容简单语法（reg/wire/always/initial/task，**不用** class/interface/covergroup）
- 自检：TB 内打印 ALL PASS / FAIL 计数，作为第一道判定
- 可分析：输出 VCD，供 check_vcd.py 独立校验
- 仿真时间：< 2 秒（vvp 运行）

## 用户确认（checkbox）

- [x] 简单语法（iverilog 兼容）
- [x] 基本功能验证（上述 TR-1~TR-10 场景即可，无需覆盖率收集）
- [ ] 测试需求确认
