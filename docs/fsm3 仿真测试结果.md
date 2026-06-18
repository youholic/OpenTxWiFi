# fsm3 仿真测试结果

## 1. 文档说明

本文记录 `tx_fsm3_rf_out` 当前阶段仿真结果，测试范围与判定标准来自以下文档：

1. `personal_file/plan/fsm3 仿真测试用例.md`
2. `personal_file/plan/TX PHY 仿真测试设计.md`
3. `personal_file/notes/testbench编写指南.md`

本次结果对应文件：

1. DUT：`OpenTxWiFi/hw/ip/tx_phy/src/tx_fsm3_rf_out.v`
2. Testbench：`OpenTxWiFi/hw/ip/tx_phy/test/tx_fsm3_rf_out_tb.v`
3. 结果日期：`2026-06-15`

---

## 2. 执行范围

1. 已执行并通过 `TC-FSM3-001` 到 `TC-FSM3-007`。
2. 与 OpenWifi 的顶层整帧对拍不在本阶段执行，转移到 `tx_top` 阶段统一完成。
3. L-STF 和 L-LTF ROM 以实际 ROM 实例化形式嵌入 DUT，未使用理想模型替换。
4. 背压场景统一以 `tx_iq_iready` 为手段。

---

## 3. 用例结果汇总

| 用例编号 | 用例名称 | 结果 | 备注 |
|---|---|---|---|
| `TC-FSM3-001` | 复位与空闲 | `PASS` | 复位后状态回到 `IDLE`，无伪 `tx_iq_ivalid/phy_tx_done` |
| `TC-FSM3-002` | 前导码长度 | `PASS` | L-STF 恰好 160 点，L-LTF 恰好 160 点 |
| `TC-FSM3-003` | 单符号发送 | `PASS` | 16 点 CP + 64 点 DATA，`phy_tx_done` 仅出现一次 |
| `TC-FSM3-004` | 多符号发送 | `PASS` | 总长度满足 `320 + 80 * S`，节拍循环正确 |
| `TC-FSM3-005` | `tx_iq_iready` 背压 | `PASS` | 暂停期间状态与计数器冻结，恢复后序列与 baseline 一致 |
| `TC-FSM3-006` | `pkt_olast` 收尾 | `PASS` | `phy_tx_done` 不早于 `pkt_olast` 所在样点，收尾后回 `IDLE` |
| `TC-FSM3-007` | 连续两帧 | `PASS` | 两帧各产生一次 `phy_tx_done`，第二帧不受第一帧污染 |

---

## 4. 关键修正记录

1. 修正 `CP_DATA` 到 `PKT_DATA` 的状态跳转条件，避免 `cp_ovalid` 未到位时提前跳转导致首个 CP 样点丢失。
2. 修正 `tx_iq_cnt` 清零时机，防止 L-STF 与 L-LTF 状态切换处出现多余一拍的空输出。
3. `cp_oready`、`pkt_oready` 从纯组合逻辑调整为受 `tx_iq_iready` 门控，消除状态切换处的多拉。
4. `TC-FSM3-005` 增加 testbench 侧逐拍序列比较，确认背压恢复后输出与 baseline 完全对齐。
5. `TC-FSM3-007` 明确等待第一帧 `phy_tx_done` 拉高后再触发第二帧 `phy_tx_start`，避免帧间状态残留。

---

## 5. 结论

1. `tx_fsm3_rf_out` 在当前模块级范围内，`TC-FSM3-001` 到 `TC-FSM3-007` 全部通过。
2. 前导码长度、CP/DATA 拼接节拍和 `phy_tx_done` 边界均与用例文档规格一致。
3. 目前未发现影响 `fsm3` 阶段收敛的阻塞问题。
4. `fsm3` 与 OpenWifi 的整帧 IQ 对拍将放在 `tx_top` 阶段统一验证。

---

## 6. 下一步

1. 在 `tx_top` 搭建端到端对拍流程，将 `fsm3` 输出的 `tx_iq_idata` 序列与 OpenWifi 参考输出逐点比对。
2. 复用当前 `fsm3` 的输入向量与统计口径，保证模块级与系统级结果可追溯。
