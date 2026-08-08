# 审查报告 — tb_axi_unalign_to_align（TB 阶段）

## 第 1 轮审查（2026-08-08）

### 步骤 1：代码级审查（verilog-sv-language 规范，来源：代码审查）

| # | 级别 | 位置 | 问题 | 结论 |
|---|------|------|------|------|
| T-01 | 🔴 严重 | tb（从设备模型） | 全局 `integer j` 被多个并发进程（从设备 always_ff、task、always_comb）共享，同一事件调度窗口内互相踩踏 | [已修复] 全部循环改用块内声明 `for (int k = ...)` |
| T-02 | 🔴 严重 | tb（check_mem） | `mem[addr+k] !== (addr+k) & 8'hFF` 运算符优先级错误（`&` 高于 `!==`），每个字节假 FAIL | [已修复] 加括号 |
| T-03 | 🔴 严重 | tb（write_txn） | 源首拍 WSTRB 语义错误：非对齐 INCR 首拍的 W 字节全在传输范围内，WSTRB 应全 1，误用 `(1<<(W-off))-1` | [已修复] 全 1 |
| T-04 | 🟡 中等 | tb（task 驱动） | 握手拍后同时间片修改驱动信号，iverilog 中 initial 先于 DUT 采样导致当拍生效（数据提前一拍） | [已修复] 握手后 `#1` 延迟再修改 |
| T-05 | 🟡 中等 | tb（从设备模型） | 从设备用 always_ff 采样 DUT 组合/寄存器输出，与 DUT NBA 更新存在同拍竞态（iverilog 调度不可控） | [已修复] 改 initial + forever；RTL 侧单块合并 |
| T-06 | 🟢 低 | tb（信号声明） | m_bid/m_rid/m_bresp/m_rresp 漏声明（隐式 1 位）；m_rdata 为 wire 但被 always_comb 驱动 | [已修复] 声明补齐、m_rdata 改 logic |
| T-07 | 🟢 低 | check_vcd.py | AR/RLAST 期望值错误（12 应为 11，TC-5 读事务为 5 次）；WLAST 边沿计数缺陷（寄存器跨事务保持 1） | [已修复] 期望修正 + valid&&last 计数 |

**通过项**：task 握手时序（先 posedge 再查 ready）✓；内存模型与数据 pattern 一致性 ✓；背压等待不依赖固定周期数（握手同步）✓；DUT 自检 + 脚本独立校验双保险 ✓。

### 步骤 2：补充审查（full-review，来源：full-review）

| 检查项 | 结果 |
|--------|------|
| 测试覆盖缺口 | 数据校验有效（expected 逐字节比对、err_cnt 实际使用）✓ |
| 文档一致性 | TB ↔ 测试方案场景（TC-1~TC-7 全对应）✓ |
| 边界处理 | 背压等待基于握手（无 flaky 固定周期）✓；连续事务覆盖跨事务污染 ✓ |
| 工具链契约 | iverilog -g2012 语法（无 class/interface/covergroup）✓ |

### 第 1 轮结论

7 个问题全部修复。进入回归审查。

## 第 2 轮审查（回归，2026-08-08）

- 重新编译（无警告）+ 全场景仿真 → **ALL PASS**
- check_vcd.py 独立校验 → **ALL PASS**（退出码 0）
- 逐项核对：T-01~T-07 修复后无复发；无新问题

### 第 2 轮结论

**连续一轮无新问题 → B3 审查通过。**
