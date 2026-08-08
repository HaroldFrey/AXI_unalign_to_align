# 最终报告 — axi_unalign_to_align（TB 阶段）

## 交付内容

| 文件 | 说明 |
|------|------|
| sim/tb_axi_unalign_to_align.sv | 测试平台（简单语法，iverilog 兼容），~490 行 |
| sim/check_vcd.py | VCD 独立分析脚本（Python 标准库），~160 行 |
| sim/tb_axi_unalign_to_align.out | 编译产物（iverilog） |
| doc/sim/需求分析_axi_unalign_to_align.md | B0 测试需求 |
| doc/sim/测试方案_axi_unalign_to_align.md | B1 测试方案（TC-1~TC-8） |
| doc/sim/语法解析_axi_unalign_to_align.md | B2 关键语法解析 |
| doc/sim/审查报告_axi_unalign_to_align.md | B3 审查循环（2 轮通过） |
| doc/sim/问题追踪_axi_unalign_to_align.md | B4 问题清单 |
| doc/sim/验证报告_axi_unalign_to_align.md | C 阶段 3 轮验证记录 |

## 测试场景覆盖（与测试方案对应）

| 场景 | 覆盖 | 结果 |
|------|------|------|
| TC-1 对齐写直通 | off=0 len=0/3 | PASS |
| TC-2 非对齐写 | off=1/3/5/7 len=0/3 | PASS |
| TC-3 对齐读直通 | off=0 len=0/3 | PASS |
| TC-4 非对齐读 | off=2/7 len=0/3 | PASS |
| TC-5 连续混合事务 | 11 事务交替（跨事务隔离） | PASS |
| TC-6 写背压 | WREADY 每 4 拍拉低 1 拍 | PASS |
| TC-7 读背压 | RVALID 每 4 拍拉低 1 拍 | PASS |
| ID/USER 透传 | 每事务断言 BID/RID/BUSER/RUSER | PASS（内嵌于 task） |

## 验证结论

- TB 自检：**ALL PASS**（0 错误）
- 脚本独立校验：5 项计数 + 地址对齐断言全部通过（退出码 0）
- C 阶段终止条件全部满足，B 阶段交付完成

## 已知局限（TB 覆盖外，RTL 侧设计局限决定）

见 doc/rtl/问题追踪_axi_unalign_to_align.md 的 L-01~L-06（单事务在途、ALEN 溢出、非 INCR 突发等）。
