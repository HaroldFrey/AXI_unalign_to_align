# 语法解析 — axi_unalign_to_align

## 总体

| 文件 | 行数 | 规模判定 |
|------|------|---------|
| rtl/axi_unalign_to_align.sv | ~300 | 单模块（读写双通道引擎合一文件） |

## 各模块关键语法（仅复杂/易错部分）

### 1. 参数化端口与 localparam

```systemverilog
parameter int DATA_WIDTH = 64   // 8 的倍数
localparam int W     = DATA_WIDTH / 8;   // 字节数
localparam int LOG_W = $clog2(W);        // 字节寻址低 log2W 位
```

- WSTRB 位宽直接由 `DATA_WIDTH/8` 派生，参数化后自动适配
- 地址对齐：`m_awaddr = {s_awaddr[ADDR_WIDTH-1:LOG_W], {LOG_W{1'b0}}}` —— 高位保留 + 低位清零

### 2. 枚举状态机（iverilog -g2012 兼容）

```systemverilog
typedef enum logic [1:0] { W_IDLE=2'b00, W_ACTIVE=2'b01, W_TAIL=2'b10, W_DONE=2'b11 } w_state_t;
```

- ⚠️ **iverilog 限制（已记录）**：enum 值出现在三元表达式 `cond ? W_TAIL : W_DONE` 中报
  "assignment requires an explicit cast"，已改为 if-else 结构
- 状态转移用组合 always_comb（默认赋值防锁存）+ 时序 always_ff 双块结构

### 3. 动态移位（桶形移位器）实现字节重排

```systemverilog
// 写方向：目标拍 = 源当前拍低 (W-off) 字节放高位置 | 源上一拍高 off 字节放低位置
//   移位量用 *8（aw_off 位宽仅 LOG_W 位，<<3 会被截断为 0——iverilog 实测）
w_out_data  <= (s_wdata << (aw_off * 8)) |
               ((w_first_done ? w_prev : '0) >> ((W - aw_off) * 8));
w_out_strb  <= (s_wstrb << aw_off) |
               ((w_first_done ? w_prev_strb : '0) >> (W - aw_off));
// 读方向：源拍 = 目标上一拍字节[off..W-1] 放低位 | 目标当前拍字节[0..off-1] 放高位
rdata_comb = (r_prev  >> (ar_off * 8)) | (m_rdata << ((W - ar_off) * 8));
```

- 移位量是**运行时变量**（事务首拍偏移），综合为桶形移位器，可综合
- `aw_off == 0` 时 `(W-aw_off)*8 == W*8` 超过数据位宽，右移结果为 0，公式自动退化为直通
- 左移溢出的高 off 字节恰好是"下一拍由 w_prev 提供"的字节，丢弃即正确

### 3b. 单块合并结构（iverilog 竞态规避的关键）

```systemverilog
// 缓冲采样（w_prev）+ 组合计算 + 输出锁存（w_out_*）合并于同一 always_ff：
// 进程内所有非阻塞 RHS 在 NBA 前求值（标准语义），不依赖仿真器跨进程调度
always_ff @(posedge clk or negedge rst_n) begin
  ...
  if (w_handshake) begin
    w_out_valid <= 1'b1;
    w_out_data  <= (s_wdata << (aw_off * 8)) | ((w_first_done ? w_prev : '0) >> ...);
    w_prev      <= s_wdata;    // 同进程：RHS 已用旧值，无竞态
  end else if ((w_state == W_TAIL) && !w_out_valid) begin
    w_out_valid <= 1'b1;
    w_out_data  <= w_prev >> ((W - aw_off) * 8);   // 尾拍锁存
  end else if (w_out_valid && m_wready) begin
    w_out_valid <= 1'b0;       // 交付完成
  end
end
```

- 教训（iverilog）：跨进程「A 块 NBA 更新 + B 块同拍读取」的顺序不可控（实测多次不一致）——合并为单块后稳定通过

### 4. 握手信号 assign 直通链

```systemverilog
assign s_awready = m_awready && (w_state == W_IDLE);   // 空闲才接受
assign s_wready  = (w_state == W_ACTIVE) ? m_wready : 1'b0;  // 背压传导
assign m_bready  = (w_state == W_DONE) ? s_bready : 1'b0;    // B 仅 W_DONE 接受
```

### 5. 复位与常量

- 异步复位低有效：`always_ff @(posedge clk or negedge rst_n)`
- 全部寄存器 `'0` 复位（`<= '0` 语法）
- 无 initial / fork / #delay / 行为级语句，可综合

## FSM 分析

| 状态机 | 状态数 | 编码 | 复位值 | 说明 |
|--------|--------|------|--------|------|
| w_state | 4 | binary 2'bxx | W_IDLE | 写通道：IDLE→ACTIVE→(TAIL)→DONE→IDLE |
| r_state | 2 | binary 1'b0 | R_IDLE | 读通道：IDLE→ACTIVE→IDLE |

两状态机互相独立（仅共享 clk/rst_n），无耦合转移。

## 综合属性表

| 属性 | 位置 | 原因 |
|------|------|------|
| 无 | — | 纯同步逻辑，无需任何综合属性；桶形移位器由综合工具自动推断 |

## 更新记录

| 日期 | 内容 |
|------|------|
| 2026-08-08 | 初版：RTL 编码完成，修复 3 处问题后通过 iverilog 语法检查 |
