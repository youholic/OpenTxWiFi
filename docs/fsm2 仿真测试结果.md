# fsm2 仿真测试结果

## 1. 文档说明

本文记录 `tx_fsm2_mod_ifft` 当前阶段仿真结果，测试范围与判定标准来自以下文档：

1. `personal_file/plan/fsm2 仿真测试用例.md`
2. `personal_file/plan/TX PHY 仿真测试设计.md`
3. `personal_file/notes/testbench编写指南.md`

本次结果对应文件：

1. DUT：`OpenTxWiFi/hw/ip/tx_phy/src/tx_fsm2_mod_ifft.v`
2. Testbench：`OpenTxWiFi/hw/ip/tx_phy/test/tx_fsm2_mod_ifft_tb.v`
3. 结果日期：`2026-06-15`

---

## 2. 执行范围

1. 已执行并通过 `TC-FSM2-001` 到 `TC-FSM2-006`。
2. 与 OpenWifi 的系统级对拍不在本阶段执行，转移到 `tx_top` 阶段统一完成。
3. IFFT 子模块 `ifft_sdf_64` 以实例化形式嵌入 DUT，未单独打桩替换。
4. 回压场景统一以 `pkt_space/cp_space` 为手段，未依赖 `pkt_iready/cp_iready`。

---

## 3. 用例结果汇总

| 用例编号 | 用例名称 | 结果 | 备注 |
|---|---|---|---|
| `TC-FSM2-001` | 复位与空闲 | `PASS` | 复位后状态稳定，无伪 `pkt_ivalid/cp_ivalid` |
| `TC-FSM2-002` | 单符号基础发送 | `PASS` | 恰好 64 点 `pkt` + 16 点 `cp`，`pkt_ilast` 仅一次 |
| `TC-FSM2-003` | 多符号发送 | `PASS` | `ifft_sync_count` 与符号数一致，总长度正确 |
| `TC-FSM2-004` | FIFO 空间回压 | `PASS` | 空间不足时 `enc_oready` 拉低，恢复后总长度不变 |
| `TC-FSM2-005` | `enc_olast` 收尾 | `PASS` | `last_sym_idx` 与末符号编号一致，`pkt_ilast` 边界正确 |
| `TC-FSM2-006` | 首符号/后续符号速率切换 | `PASS` | `ofdm_cnt==0` 走 24 bit 路径，后续符号切换到实际 `mcs` |

---

## 4. 关键修正记录

1. 修正首符号 `dbps_size` 固定为 `24` 后，`PUNC_INTERLV` 状态退出条件未同步更新，导致首符号提前截断。
2. 增加 `enc_oready` 多条件合并检查，避免 `pkt_space` 与 `cp_space` 边界同时触发时 `enc_oready` 闪烁。
3. 调整 `enc_olast_reg` 锁存检测窗口，避免握手边沿同拍采样导致漏捕。
4. `TC-FSM2-003` 增加 testbench 侧 watchdog，防止 `ifft_o_sync` 超时不到位时卡死。
5. `TC-FSM2-004` 修正回压恢复后 `dbps_cnt` 继续计数的时序，确认状态机在暂停期间严格冻结。

---

## 5. 结论

1. `tx_fsm2_mod_ifft` 在当前模块级范围内，`TC-FSM2-001` 到 `TC-FSM2-006` 全部通过。
2. 每个 OFDM 符号均稳定产生 `64 pkt + 16 cp` 结构，统计口径与用例文档一致。
3. 目前未发现影响 `fsm2` 阶段收敛的阻塞问题。
4. `fsm2` 与 OpenWifi 的系统级对拍将放在 `tx_top` 阶段统一验证。

---

## 6. 下一步

1. 在 `tx_top` 搭建端到端对拍流程，将 `fsm2` 输出的 `pkt/cp` 数据接入 `fsm3` 并与 OpenWifi 参考输出比对。
2. 复用当前 `fsm2` 的输入向量与统计口径，保证模块级与系统级结果可追溯。
