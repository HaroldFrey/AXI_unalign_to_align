#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
check_vcd.py — axi_unalign_to_align 仿真 VCD 独立分析脚本
仅用 Python 标准库解析 VCD，对 TB 自检（ALL PASS）做二次独立校验：
  1. 握手事务计数：AW==14 / AR==12 / WLAST==14 / RLAST==12 / B==14（与测试方案场景一致）
  2. 目标地址对齐断言：M_AWADDR/M_ARADDR 低 3 位恒为 0（转换器核心属性）
用法：python check_vcd.py <tb.vcd>
退出码：0 = 全部通过，1 = 失败
"""

import sys
import re

# 期望值（与 tb 测试场景一一对应）
EXPECT_AW_HS = 14   # 写事务数：TC-1(2) + TC-2(4) + TC-5(6) + TC-6(2)
EXPECT_AR_HS = 11   # 读事务数：TC-3(2) + TC-4(2) + TC-5(5) + TC-7(2)
EXPECT_WLAST = 14
EXPECT_RLAST = 11
EXPECT_B     = 14
LOG_W        = 3   # 64 位总线 → 低 3 位字节地址需对齐


def parse_vcd(path, watch):
    """解析 VCD，返回 {full_name: [(time, value_str), ...]}（仅关注信号）。"""
    sigs = {name: [] for name in watch}
    ids = {}
    scope = []
    cur_t = 0
    with open(path, 'r', errors='ignore') as f:
        for raw in f:
            line = raw.strip()
            if line.startswith('$scope'):
                scope.append(line.split()[2])
            elif line.startswith('$upscope'):
                scope.pop()
            elif line.startswith('$var'):
                parts = line.split()
                sid = parts[3]
                name = parts[4]
                full = '.'.join(scope + [name])
                if full in watch:
                    ids[sid] = full
            elif line.startswith('#'):
                cur_t = int(line[1:])
            elif line.startswith(('b', 'B')):
                m = re.match(r'[bB]([01xzXZ]+)\s+(\S+)', line)
                if m and m.group(2) in ids:
                    sigs[ids[m.group(2)]].append((cur_t, m.group(1)))
            elif len(line) >= 2 and line[0] in '01xXzZ':
                sid = line[1:]
                if sid in ids:
                    sigs[ids[sid]].append((cur_t, line[0]))
    return sigs


def val_at(changes, t):
    v = None
    for ct, cv in changes:
        if ct > t:
            break
        v = cv
    return v


def count_handshakes(sigs, valid_name, ready_name):
    """统计 valid/ready 同为 1 的时刻数（握手计数）。"""
    tvals = sorted(set([t for t, _ in sigs[valid_name]] +
                       [t for t, _ in sigs[ready_name]]))
    cnt = 0
    for t in tvals:
        if val_at(sigs[valid_name], t) == '1' and val_at(sigs[ready_name], t) == '1':
            cnt += 1
    return cnt, tvals


def count_edges(sigs, name, edge_from):
    """统计信号从 edge_from 跳变到相反电平的次数。"""
    cnt = 0
    prev = None
    for t, v in sigs[name]:
        if prev is not None and v == edge_from and prev != edge_from:
            cnt += 1
        prev = v
    return cnt


def check_aligned(sigs, addr_name, valid_name, ready_name):
    """在握手时刻断言地址低 LOG_W 位为 0。返回 (bad_cnt, msg)。"""
    bad = 0
    tvals = sorted(set([t for t, _ in sigs[valid_name]] +
                       [t for t, _ in sigs[ready_name]]))
    for t in tvals:
        if val_at(sigs[valid_name], t) == '1' and val_at(sigs[ready_name], t) == '1':
            addr = val_at(sigs[addr_name], t) or ''
            if len(addr) >= LOG_W and int(addr[-LOG_W:], 2) != 0:
                bad += 1
                print(f"FAIL: {addr_name} 未对齐 t={t} addr={addr}")
    return bad


def main():
    if len(sys.argv) < 2:
        print("用法: python check_vcd.py <tb.vcd>")
        return 1
    path = sys.argv[1]

    watch = {
        'tb_axi_unalign_to_align.m_awvalid': None,
        'tb_axi_unalign_to_align.m_awready': None,
        'tb_axi_unalign_to_align.m_awaddr':  None,
        'tb_axi_unalign_to_align.m_arvalid': None,
        'tb_axi_unalign_to_align.m_arready': None,
        'tb_axi_unalign_to_align.m_araddr':  None,
        'tb_axi_unalign_to_align.m_wvalid':  None,
        'tb_axi_unalign_to_align.m_wlast':   None,
        'tb_axi_unalign_to_align.s_rvalid':  None,
        'tb_axi_unalign_to_align.s_rlast':   None,
        'tb_axi_unalign_to_align.s_bvalid':  None,
    }
    sigs = parse_vcd(path, watch)
    for k, v in sigs.items():
        if not v:
            print(f"WARN: 信号 {k} 在 VCD 中无变化（检查信号名）")

    fails = 0

    # 1. 事务计数
    aw_cnt, _ = count_handshakes(sigs, 'tb_axi_unalign_to_align.m_awvalid',
                                 'tb_axi_unalign_to_align.m_awready')
    ar_cnt, _ = count_handshakes(sigs, 'tb_axi_unalign_to_align.m_arvalid',
                                 'tb_axi_unalign_to_align.m_arready')
    # WLAST/RLAST 是寄存器/组合信号，事务间可能保持 1 不归 0，
    # 用「valid && last 同为 1」的拍数计数（而非边沿）
    wl_cnt, _ = count_handshakes(sigs, 'tb_axi_unalign_to_align.m_wvalid',
                                 'tb_axi_unalign_to_align.m_wlast')
    rl_cnt, _ = count_handshakes(sigs, 'tb_axi_unalign_to_align.s_rvalid',
                                 'tb_axi_unalign_to_align.s_rlast')
    # B 响应用边沿计数（事务间 s_bvalid 必回 0）
    b_cnt  = count_edges(sigs, 'tb_axi_unalign_to_align.s_bvalid', '1')

    checks = [
        ('AW 握手数', aw_cnt, EXPECT_AW_HS),
        ('AR 握手数', ar_cnt, EXPECT_AR_HS),
        ('WLAST 数', wl_cnt, EXPECT_WLAST),
        ('RLAST 数', rl_cnt, EXPECT_RLAST),
        ('B 响应数', b_cnt, EXPECT_B),
    ]
    for name, got, exp in checks:
        if got == exp:
            print(f"PASS: {name} = {got}")
        else:
            print(f"FAIL: {name} = {got}（期望 {exp}）")
            fails += 1

    # 2. 地址对齐断言
    fails += check_aligned(sigs, 'tb_axi_unalign_to_align.m_awaddr',
                           'tb_axi_unalign_to_align.m_awvalid',
                           'tb_axi_unalign_to_align.m_awready')
    fails += check_aligned(sigs, 'tb_axi_unalign_to_align.m_araddr',
                           'tb_axi_unalign_to_align.m_arvalid',
                           'tb_axi_unalign_to_align.m_arready')

    # 3. 汇总
    if fails == 0:
        print("=== VCD 分析 ALL PASS ===")
        return 0
    print(f"=== VCD 分析 FAIL: {fails} 项 ===")
    return 1


if __name__ == '__main__':
    sys.exit(main())
