# fsm1 仿真测试结果

## 1. 文档说明

本文记录 `tx_fsm1_bb_gen` 当前阶段仿真结果，测试范围与判定标准来自以下文档：

1. `personal_file/plan/fsm1 仿真测试用例.md`
2. `personal_file/plan/TX PHY 仿真测试设计.md`
3. `personal_file/notes/testbench编写指南.md`

本次结果对应文件：

1. DUT：`OpenTxWiFi/hw/ip/tx_phy/src/tx_fsm1_bb_gen.v`
2. Testbench：`OpenTxWiFi/hw/ip/tx_phy/test/tx_fsm1_bb_gen_tb.v`
3. 结果日期：`2026-04-14`

---

## 2. 执行范围

1. 已执行并通过 `TC-FSM1-001` 到 `TC-FSM1-007`。
2. `TC-FSM1-008`（与 OpenWifi 对拍）不在本阶段执行，转移到 `tx_top` 阶段统一完成。
3. BRAM 模型保留“同步一拍延迟”读取方式。
4. 两帧相关场景按 OpenWifi `fsm1` 每帧结束复位的行为，在两帧激励之间加入复位。

---

## 3. 用例结果汇总

| 用例编号 | 用例名称 | 结果 | 备注 |
|---|---|---|---|
| `TC-FSM1-001` | 复位与空闲行为 | `PASS` | 复位与空闲窗口稳定 |
| `TC-FSM1-002` | 单帧基础发送 | `PASS` | `enc_ilast` 单次出现 |
| `TC-FSM1-003` | `enc_iready` 背压 | `PASS` | 背压恢复后长度与序列一致 |
| `TC-FSM1-004` | 跨 64bit BRAM 边界 | `PASS` | 地址递增与边界行为正确 |
| `TC-FSM1-005` | 非整除 `N_DBPS` 的 PAD | `PASS` | PAD 收尾和长度公式一致 |
| `TC-FSM1-006` | PAD 边界场景 | `PASS` | `TAIL/PAD` 交界时序正确 |
| `TC-FSM1-007` | 两帧场景（帧间复位） | `PASS` | 两帧互不污染，第二帧正常收尾 |

---

## 4. 关键修正记录

1. 修复背压触发逻辑，避免同一握手位置重复触发导致卡死。
2. 增加驱动侧 watchdog，防止异常时 testbench 无法退出当前用例。
3. 调整 reset 检查窗口，避免复位切换边沿误报。
4. `TC-FSM1-007` 改为两帧之间显式复位，以匹配 OpenWifi `fsm1` 的帧级复位行为。

---

## 5. 结论

1. `tx_fsm1_bb_gen` 在当前模块级范围内，`TC-FSM1-001` 到 `TC-FSM1-007` 全部通过。
2. 目前未发现影响 `fsm1` 阶段收敛的阻塞问题。
3. `fsm1` 与 OpenWifi 的对拍将放在 `tx_top` 阶段统一验证。

---

## 6. 下一步

1. 在 `tx_top` 搭建端到端对拍流程，执行原 `TC-FSM1-008` 对应验证目标。
2. 复用当前 `fsm1` 的输入向量与统计口径，保证模块级与系统级结果可追溯。
