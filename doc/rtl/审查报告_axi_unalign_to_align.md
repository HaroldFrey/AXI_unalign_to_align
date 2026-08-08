# 审查报告 — axi_unalign_to_align

> 审查循环记录：A3 每轮审查 → 修复 → 回归，直到连续一轮无新问题。

## 第 1 轮审查（2026-08-08）

### 步骤 1：代码级审查（verilog-sv-language 规范，来源：代码审查）

| # | 级别 | 所属模块 | 问题 | 结论 |
|---|------|---------|------|------|
| R-01 | 🔴 严重 | rtl/axi_unalign_to_align.sv (B 通道) | `b_handshake = m_bvalid && s_bready` 无条件定义。下游在 W_TAIL 期间返回 B 且主机 BREADY=1 时，B 已悄悄握手，进入 W_DONE 后 m_bvalid 已拉低 → **W_DONE 死锁**，转换器永久卡死 | [已修复] `m_bready` 限定 `(w_state==W_DONE) ? s_bready : 0`，B 延迟至多 1 拍交付（AXI 合法） |
| R-02 | 🔴 严重 | rtl/axi_unalign_to_align.sv (W 数据路径) | `w_prev` 在尾拍输出后残留源末拍数据，且非对齐事务 2 首拍输出 `(s_wdata<<off) \| (w_prev>>(W-off)*8)` 中低 off 字节采用残留值，WSTRB 低 off 位也残留为 1 → **跨事务首拍出现幽灵字节** | [已修复] 尾拍握手（w_tail_handshake）时清零 w_prev/w_prev_strb |
| R-03 | 🟢 低 | rtl/axi_unalign_to_align.sv (FSM) | `unique case` 在 iverilog -g2012 兼容性风险；enum 值用于三元表达式报 "requires an explicit cast" | [已修复] 改普通 `case`；三元改 if-else |
| R-04 | 🟢 低 | rtl/axi_unalign_to_align.sv | `w_prev_user` 寄存器声明并写入但从未使用（WUSER 同拍直通） | [已修复] 删除 |
| R-05 | 🟢 低 | rtl/axi_unalign_to_align.sv | `STRB_W` localparam 与 `W` 冗余 | [保留] 无实际危害，可读性可接受 |

**代码级审查通过项**：可综合性（无 initial/fork/#delay）✓；锁存器（always_comb 全默认赋值 + case default）✓；赋值规范（always_ff 非阻塞 / always_comb 阻塞）✓；复位安全（全部 9 组寄存器均有异步复位）✓；CDC（单时钟域无 CDC）✓；关键路径（8 字节桶形移位 + 2 级 OR，逻辑级适中）✓。

### 步骤 2：补充审查（full-review，来源：full-review）

| # | 级别 | 位置 | 问题 | 结论 |
|---|------|------|------|------|
| R-06 | 🟡 中等 | 设计方案_端口列表 | 端口列表遗漏 AWCACHE/ARCACHE（代码已实现，AXI4 必需信号），文档与代码不一致 | [已修复] 端口列表补充 CACHE |
| R-07 | 🟡 中等 | 设计方案_资源预估 | FF 估算 ~80 低估：实际 w_prev 64 + w_prev_strb 8 + r_prev 64 + r_prev_user 1 + 控制 ~13 ≈ 150 | [已修复] 更新为 ~150 |
| R-08 | 🟢 低 | 设计方案_实现要点 | 尾拍 WUSER 取值未说明（代码填 0） | [已修复] 补充说明"尾拍 WUSER 填 0" |

**full-review 通过项**：文档↔代码参数一致（DATA_WIDTH/ADDR_WIDTH/ID_WIDTH/USER_WIDTH 默认值与允许范围）✓；边界处理（ALEN 溢出、非法突发、非法 WSTRB 已在设计文档"边界情况"记录）✓；行数引用（~300 行 vs 实际 322 行）✓。

### 第 1 轮结论

发现 5 个问题全部修复，2 个保留（无危害）。进入回归审查。

## 第 2 轮审查（回归，2026-08-08）

- 重新编译：`iverilog -g2012 -tnull rtl/axi_unalign_to_align.sv` → **通过，无警告**
- 重新逐项核对修复后的代码：
  - R-01 修复后：b_handshake 仅在 W_DONE 成立，W_TAIL 期间 m_bready=0 保持 m_bvalid → 无死锁 ✓
  - R-02 修复后：尾拍握手清零，w_handshake 与 w_tail_handshake 互斥（W_TAIL 时 s_wready=0）✓
  - R-03/R-04 修复后语法通过 ✓
- 协议再验（W=8, off=3 写 2 拍 / 读 2 拍场景逐拍推演）→ 数据映射、WLAST、RLAST、长度 +1 全部正确 ✓
- full-review 复查：文档 3 项已修复，无新问题 ✓

### 第 2 轮结论

**连续一轮无新问题 → A3 审查通过**，进入 A4 问题追踪。

## 第 3 轮审查（C 阶段回退补充，2026-08-08）

> C 阶段仿真发现 RTL 动态问题，按 C3 规则回退审查（静态审查无法发现的动态竞态）：

| # | 级别 | 所属模块 | 问题 | 结论 |
|---|------|---------|------|------|
| R-09 | 🔴 严重 | rtl (R 数据路径) | 读方向重排公式左右颠倒：`(m_rdata >> off*8)` 与 `(r_prev << (W-off)*8)` 角色互换 | [已修复] 正确公式 `(r_prev >> off*8)` `(m_rdata << (W-off)*8)`，同步修正设计/语法解析文档 |
| R-10 | 🔴 严重 | rtl (移位) | `(aw_off << 3)` 结果按 aw_off 位宽（LOG_W 位）截断，`1<<3=0b1000→0`，移位量恒 0 | [已修复] 改用 `aw_off * 8`（32 位结果），读通道同修 |
| R-11 | 🔴 严重 | rtl (W 数据路径) | 跨事务首拍污染：w_prev 残留混入下一事务目标首拍低 off 字节，WSTRB 残留为 1 | [已修复] 加 w_first_done 标志，目标首拍低 off 字节/位强制 0 |
| R-12 | 🔴 严重 | rtl (W 数据路径) | iverilog 跨进程同沿竞态：输出锁存/组合计算与数据缓冲分属不同 always_ff，iverilog 调度顺序不可控导致握手拍读到 NBA 后值（真实硬件无此问题） | [已修复] 缓冲+计算+锁存合并为单 always_ff（进程内 RHS 在 NBA 前求值，标准语义） |
| R-13 | 🟢 低 | rtl (W 数据路径) | W 通道 +1 拍输出流水延迟（对齐传输不再零开销） | [接受] AXI 从设备标准做法，已更新设计文档 |

**回归**：修复后 iverilog 编译无警告 → vvp 全场景 ALL PASS → check_vcd.py 全部通过（退出码 0）。

## 审查通过确认

- [x] 代码级审查（verilog-sv-language）通过（第 1~3 轮）
- [x] 补充审查（full-review）通过
- [x] 回归审查（第 2、3 轮）无新问题
