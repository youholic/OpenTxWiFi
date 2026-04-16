# fsm3 仿真测试用例

## 1. 文档说明

本文档用于定义 `OpenTxWiFi/hw/ip/tx_phy/src/tx_fsm3_rf_out.v` 中 `tx_fsm3_rf_out` 模块的仿真测试范围、测试用例和通过标准。

本用例文档基于以下已有设计资料整理：

1. `personal_file/plan/TX PHY 仿真测试设计.md`
2. `personal_file/plan/dot11_tx 重构设计.md`
3. `personal_file/plan/fsm2 仿真测试用例.md`
4. `personal_file/notes/testbench编写指南.md`

本文档聚焦 `fsm3` 自身，不覆盖顶层 `tx_top` 与 OpenWifi 的对拍；这类参考对拍统一放到顶层整帧测试中处理。

---

## 2. DUT 信息

- 模块名：`tx_fsm3_rf_out`
- 源码路径：`OpenTxWiFi/hw/ip/tx_phy/src/tx_fsm3_rf_out.v`
- 对应职责：输出 Legacy 前导码 L-STF、L-LTF，并将 `cp_fifo` 与 `pkt_fifo` 数据按 `CP 16 点 + DATA 64 点` 的顺序拼接输出
- 上游接口：`cp_ovalid`、`cp_odata`、`pkt_ovalid`、`pkt_odata`、`pkt_olast`
- 下游接口：`tx_iq_ivalid`、`tx_iq_idata`、`phy_tx_done`

顶层接口如下：

```verilog
module tx_fsm3_rf_out (
    input   wire        clk,
    input   wire        arest,
    input   wire        phy_tx_start,
    output  reg         phy_tx_done,

    input   wire        cp_ovalid,
    input   wire [31:0] cp_odata,
    output  reg         cp_oready,

    input   wire        pkt_ovalid,
    input   wire [31:0] pkt_odata,
    input   wire        pkt_olast,
    output  reg         pkt_oready,

    input   wire        tx_iq_iready,
    output  reg         tx_iq_ivalid,
    output  reg  [31:0] tx_iq_idata
);
```

模块内部状态为：

1. `IDLE`
2. `L_STF`
3. `L_LTF`
4. `CP_DATA`
5. `PKT_DATA`

---

## 3. 测试目标

本模块仿真需要确认以下内容：

1. `phy_tx_start` 能从 `IDLE` 正常拉起发送流程。
2. L-STF 固定输出 160 点，L-LTF 固定输出 160 点。
3. 每个 OFDM 符号都按“先 16 点 CP、再 64 点 DATA”的节拍输出。
4. `cp_oready` 与 `pkt_oready` 只在对应阶段有效，并正确受 `tx_iq_iready` 控制。
5. `tx_iq_iready` 拉低时，FSM3 会暂停而不是跳样或提前结束。
6. `pkt_olast` 只在最后一个数据样点触发 `phy_tx_done`。
7. `phy_tx_done` 只出现一次，并且只在正确的帧尾位置拉高。
8. 输出过程中不出现 `X/Z` 传播到 `tx_iq_idata`、`tx_iq_ivalid`、`phy_tx_done`。

---

## 4. 测试重点与风险点

结合 `TX PHY 仿真测试设计.md` 和 `dot11_tx 重构设计.md`，`fsm3` 当前最值得优先覆盖的风险点如下：

1. `FSM3_curr_state` 只在 `tx_iq_iready` 为高时跳转，背压场景下状态冻结是否正确是核心风险。
2. `CP_DATA` 和 `PKT_DATA` 的状态跳转同时依赖计数器与 `cp_ovalid/pkt_ovalid`，容易出现边界 off-by-one。
3. `phy_tx_done` 在 `PKT_DATA` 的最后一点上拉高，如果 `pkt_olast` 或 `tx_iq_iready` 配合不当，很容易提前或延后。
4. `cp_oready`、`pkt_oready` 当前是组合逻辑，容易在状态切换处出现多拉或少拉。
5. L-STF 和 L-LTF ROM 地址由 `tx_iq_cnt` 直接驱动，长度判断若出错会直接破坏前导码节拍。

---

## 5. 输入组织约定

建议 testbench 将 `fsm3` 的输入分成两类：

1. 前导码阶段
   无需外部喂数，只需验证 L-STF/L-LTF 的时长和握手行为。

2. 数据阶段
   明确构造 `cp_odata` 和 `pkt_odata` 序列，用固定、易识别的数据模式检查输出顺序。

推荐约定如下：

1. `cp_odata` 用单调递增或固定标记序列，便于确认 16 点 CP 顺序。
2. `pkt_odata` 用另一组明显不同的模式，便于区分 CP 与 DATA。
3. `pkt_olast` 只在整帧最后一个 DATA 样点上拉高一次。
4. 需要测试暂停恢复时，优先修改 `tx_iq_iready`。

---

## 6. 预期长度与统计

对 `fsm3` 来说，最关键的是输出结构长度正确。建议 testbench 统一统计：

1. `l_stf_valid_count`
2. `l_ltf_valid_count`
3. `cp_valid_count`
4. `pkt_valid_count`
5. `phy_tx_done_count`
6. `total_iq_valid_count`

如果一共发送 `S` 个 OFDM 数据符号，则期望：

1. `l_stf_valid_count = 160`
2. `l_ltf_valid_count = 160`
3. `cp_valid_count = 16 * S`
4. `pkt_valid_count = 64 * S`
5. `phy_tx_done_count = 1`

因此：

1. `total_iq_valid_count = 320 + 80 * S`

---

## 7. 测试流程

建议按以下顺序执行：

1. 复位与空闲行为
2. 仅前导码发送
3. 单符号发送
4. 多符号发送
5. `tx_iq_iready` 背压
6. `pkt_olast` 收尾
7. 连续两帧

如果前面的接口与长度场景未通过，不进入更复杂的多帧与背压场景。

---

## 8. 测试用例总表

| 编号 | 名称 | 目标 | 重点检查 |
|---|---|---|---|
| `TC-FSM3-001` | 复位与空闲 | 检查复位后状态和输出是否稳定 | `tx_iq_ivalid`、`phy_tx_done`、未知态 |
| `TC-FSM3-002` | 前导码长度 | 检查 L-STF/L-LTF 输出节拍 | `160 + 160` 点、状态切换 |
| `TC-FSM3-003` | 单符号发送 | 检查 `CP 16 + DATA 64` 的基本结构 | `cp_oready`、`pkt_oready`、单次 `done` |
| `TC-FSM3-004` | 多符号发送 | 检查多符号连续拼接 | `16/64` 节拍重复、总长度 |
| `TC-FSM3-005` | `tx_iq_iready` 背压 | 检查暂停恢复行为 | 状态冻结、输出不跳样 |
| `TC-FSM3-006` | `pkt_olast` 收尾 | 检查最终 `phy_tx_done` 边界 | `done` 时机、只出现一次 |
| `TC-FSM3-007` | 连续两帧 | 检查帧间独立性 | 第二帧不受第一帧污染 |

---

## 9. 详细测试用例

### TC-FSM3-001 复位与空闲

**目的**

1. 验证复位后 FSM3 回到 `IDLE`。
2. 验证空闲时不会无故输出 IQ 数据。

**激励步骤**

1. `arest=1` 持续 8 到 16 拍。
2. 释放 `arest`。
3. 保持 `phy_tx_start=0`、`tx_iq_iready=1` 持续 16 到 32 拍。

**观测点**

1. `FSM3_curr_state`
2. `tx_iq_ivalid`
3. `phy_tx_done`
4. `cp_oready`
5. `pkt_oready`

**通过标准**

1. 复位后状态回到 `IDLE`。
2. 空闲期间 `tx_iq_ivalid=0`。
3. 空闲期间 `phy_tx_done=0`。
4. 关键输出无 `X/Z`。

### TC-FSM3-002 前导码长度

**目的**

1. 验证 L-STF 固定 160 点。
2. 验证 L-LTF 固定 160 点。

**激励步骤**

1. 给 `phy_tx_start` 一个单拍脉冲。
2. 暂不提供 `cp_ovalid` 和 `pkt_ovalid`，让 DUT 先完成前导码输出。
3. `tx_iq_iready` 全程保持为 1。

**观测点**

1. `l_stf_valid_count`
2. `l_ltf_valid_count`
3. `FSM3_curr_state`
4. `tx_iq_cnt`

**通过标准**

1. L-STF 恰好输出 160 点。
2. L-LTF 恰好输出 160 点。
3. 前导码结束后状态转入 `CP_DATA`。

### TC-FSM3-003 单符号发送

**目的**

1. 验证单符号的 `CP 16 + DATA 64` 输出结构。
2. 验证 `phy_tx_done` 在单符号末尾正确拉高。

**激励步骤**

1. 构造 16 个 `cp_odata` 样点和 64 个 `pkt_odata` 样点。
2. 在最后一个 `pkt_odata` 样点上设置 `pkt_olast=1`。
3. `cp_ovalid`、`pkt_ovalid` 均按需给高。
4. `tx_iq_iready` 全程保持为 1。

**观测点**

1. `cp_valid_count`
2. `pkt_valid_count`
3. `phy_tx_done_count`
4. `cp_oready`
5. `pkt_oready`

**通过标准**

1. 单符号阶段恰好输出 16 个 CP 样点。
2. 单符号阶段恰好输出 64 个 DATA 样点。
3. `phy_tx_done` 只出现一次。
4. `phy_tx_done` 出现在最后一个 DATA 样点。

### TC-FSM3-004 多符号发送

**目的**

1. 验证多符号时 `CP_DATA -> PKT_DATA -> CP_DATA` 的循环行为。
2. 验证总长度和节拍正确。

**激励步骤**

1. 构造 2 到 3 个 OFDM 符号的 `cp_odata/pkt_odata` 输入流。
2. 仅最后一个符号的最后一个 DATA 样点设置 `pkt_olast=1`。
3. `tx_iq_iready` 全程保持为 1。

**观测点**

1. `cp_valid_count`
2. `pkt_valid_count`
3. `total_iq_valid_count`
4. 状态切换顺序

**通过标准**

1. 每个符号都严格按 16 点 CP 后接 64 点 DATA 输出。
2. 总输出长度满足 `320 + 80 * S`。
3. 只有最后一个符号末尾出现 `phy_tx_done`。

### TC-FSM3-005 `tx_iq_iready` 背压

**目的**

1. 验证下游背压时 FSM3 会暂停而不是跳样。
2. 验证恢复后数据顺序不乱。

**激励步骤**

1. 先运行一次无背压 baseline。
2. 用同一组输入再次发送。
3. 在 L-LTF、CP_DATA、PKT_DATA 三个阶段分别插入若干拍 `tx_iq_iready=0`。

**观测点**

1. `FSM3_curr_state`
2. `tx_iq_cnt`
3. `tx_iq_ivalid`
4. 输出序列与 baseline 比较

**通过标准**

1. `tx_iq_iready=0` 期间状态和计数器冻结。
2. 恢复后输出序列与 baseline 完全一致，仅整体延后。
3. 不允许丢样、重样、提前 `phy_tx_done`。

### TC-FSM3-006 `pkt_olast` 收尾

**目的**

1. 验证 `pkt_olast` 只在最后一个 DATA 样点触发 `phy_tx_done`。
2. 验证收尾后状态能回到 `IDLE`。

**激励步骤**

1. 构造至少 2 个符号的输入流。
2. 在最后一个符号末尾设置 `pkt_olast=1`。
3. 观察 `phy_tx_done` 和状态跳转。

**观测点**

1. `pkt_olast`
2. `phy_tx_done`
3. `FSM3_next_state`
4. `FSM3_curr_state`

**通过标准**

1. `phy_tx_done` 不早于 `pkt_olast` 所在样点。
2. `phy_tx_done` 只出现一次。
3. 收尾后状态回到 `IDLE`。

### TC-FSM3-007 连续两帧

**目的**

1. 验证一帧结束后 FSM3 能回到初态。
2. 验证第二帧不受第一帧残留状态影响。

**激励步骤**

1. 发送第一帧，等待 `phy_tx_done`。
2. 重新准备第二组 `cp_odata/pkt_odata`。
3. 再次给 `phy_tx_start` 单拍脉冲。

**观测点**

1. 两帧各自的 `total_iq_valid_count`
2. 两帧各自的 `phy_tx_done_count`
3. 第二帧起始状态和计数器

**通过标准**

1. 两帧都各自产生一次 `phy_tx_done`。
2. 第二帧起始前状态已回到 `IDLE`。
3. 第二帧输出只由第二帧输入决定。

---

## 10. 建议观测信号

除顶层端口外，建议 testbench 直接观察以下内部寄存器：

1. `dut.FSM3_curr_state`
2. `dut.FSM3_next_state`
3. `dut.tx_iq_cnt`
4. `dut.phy_tx_done`

这些信号不应作为正式接口依赖，但很适合作为 white-box 自检点。

---

## 11. Testbench 组织建议

结合 `testbench编写指南.md`，建议 `OpenTxWiFi/hw/ip/tx_phy/test/tx_fsm3_rf_out_tb.v` 采用以下结构：

1. 一个主 tb 文件，对应多个 testcase。
2. 用 `parameter integer TESTCASE = 0;` 调度用例。
3. 统一保留 `record_fail`、`start_case`、`finish_case`。
4. 将 CP/PKT 输入装载、`phy_tx_start` 驱动、IQ 输出抓取、结果检查分成独立 task。
5. 基线与背压场景使用同一组输入做逐拍比较。

建议至少准备以下公共 task：

1. `apply_reset_cycles`
2. `hold_idle_cycles`
3. `load_cp_stream_case_a`
4. `load_pkt_stream_case_a`
5. `pulse_phy_tx_start`
6. `drive_tx_iq_backpressure`
7. `capture_iq_stream`
8. `check_preamble_lengths`
9. `check_symbol_structure`
10. `check_done_position`

---

## 12. 结果记录要求

每个 testcase 至少记录以下内容：

1. 测试编号
2. 符号数
3. `l_stf_valid_count`
4. `l_ltf_valid_count`
5. `cp_valid_count`
6. `pkt_valid_count`
7. `phy_tx_done_count`
8. 通过或失败

如果失败，日志至少要打印：

1. 失败 testcase
2. 当前 cycle
3. 当前状态和关键计数器
4. 期望值与实际值

---

## 13. 退出条件

满足以下条件，可认为 `tx_fsm3_rf_out` 通过当前阶段仿真验证：

1. `TC-FSM3-001` 到 `TC-FSM3-007` 全部通过。
2. 所有用例中均未发现 `X/Z`、握手死锁、前导码长度错误、CP/DATA 边界错误和重复 `phy_tx_done`。
3. 每个 OFDM 符号都能稳定形成 `16 cp + 64 data` 结构。
