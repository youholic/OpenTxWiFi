# fsm1 仿真测试用例

## 1. 文档说明

本文档用于定义 `OpenTxWiFi/hw/ip/tx_phy/src/tx_fsm1_bb_gen.v` 中 `tx_fsm1_bb_gen` 模块的仿真测试范围、测试用例和通过标准。

本用例文档基于以下已有设计资料整理：

1. `personal_file/plan/TX PHY 仿真测试设计.md`
2. `personal_file/plan/dot11_tx 重构设计.md`
3. `personal_file/notes/testbench编写指南.md`

本文档聚焦 `fsm1` 自身，不覆盖 `fsm2`、`fsm3` 和顶层 IQ 输出链路。

---

## 2. DUT 信息

- 模块名：`tx_fsm1_bb_gen`
- 源码路径：`OpenTxWiFi/hw/ip/tx_phy/src/tx_fsm1_bb_gen.v`
- 对应职责：Legacy 路径下的 L-SIG、SERVICE、PSDU、CRC、TAIL、PAD 比特流生成，以及扰码、卷积编码输出
- 下游接口：`enc_idata[1:0]`、`enc_ivalid`、`enc_ilast`

顶层接口如下：

```verilog
module tx_fsm1_bb_gen (
    input  wire        clk,
    input  wire        arest,

    input  wire        phy_tx_start,
    input  wire [3:0]  mcs,
    input  wire [6:0]  data_scram_seed,
    input  wire [63:0] bram_din,
    output reg  [8:0]  bram_addr,

    input  wire        enc_iready,
    output wire        enc_ivalid,
    output wire        enc_ilast,
    output wire [1:0]  enc_idata
);
```

模块内部状态为：

1. `IDLE`
2. `L_SIG`
3. `SERVICE`
4. `PSDU_DATA`
5. `PSDU_CRC`
6. `TAIL`
7. `PAD`

---

## 3. 测试目标

本模块仿真需要确认以下内容：

1. `phy_tx_start` 能从 `IDLE` 正常拉起整帧发送。
2. `mcs` 对应的 `N_DBPS` 选择正确。
3. `bram_addr` 递增时机正确，尤其是跨 64bit 边界时不丢 bit、不重 bit。
4. `enc_iready` 拉低时，状态机和计数器会暂停而不是乱跳。
5. `enc_ivalid` 覆盖整帧有效窗口，`enc_ilast` 只在帧尾握手点出现一次。
6. L-SIG 与 DATA 两段编码边界正确，L-SIG 结束后卷积编码器会重新复位。
7. SERVICE、PSDU、CRC、TAIL、PAD 的长度边界符合设计预期。
8. 输出编码流与参考模型或 OpenWifi Legacy 路径在结构上无明显偏差。

---

## 4. 测试重点与风险点

结合 `TX PHY 仿真测试设计.md` 和 `dot11_tx 重构设计.md`，`fsm1` 当前最值得优先覆盖的风险点如下：

1. `PSDU_BIT_LEN` 由 `bram_din[16:5]` 推导，长度字段和发送长度可能出现边界偏差。
2. `last_bit` 在 `psdu_bit_cnt[5:0] == 62` 时锁存 `bram_din[63]`，跨字边界容易出现丢 1bit 或重 1bit。
3. `dbps_bit_cnt` 从 `SERVICE` 开始累计，`TAIL` 到 `PAD` 的切换最容易出现 off-by-one。
4. `enc_ivalid` 是状态相关信号，不随 `enc_iready` 拉低；统计输出长度时必须按 `enc_ivalid && enc_iready` 计数。
5. `enc_ilast` 只由 `PAD` 和 `dbps_bit_cnt == N_DBPS - 1` 决定，整除 `N_DBPS` 的场景必须单独验证。

---

## 5. 输入组织约定

为了让 testcase 行为稳定、可重复，建议 testbench 明确约定 BRAM 输入格式：

1. `bram_addr == 0`
   低 24bit 提供 L-SIG 比特序列，`bram_din[16:5]` 同时被 DUT 解释为长度字段。

2. `bram_addr >= 1`
   提供 PSDU 数据，每个地址对应 64bit 数据字。

3. PSDU 比特顺序
   DUT 直接读取 `bram_din[psdu_bit_cnt[5:0]]`，即默认按 bit0 到 bit63 的方向消费。

4. 跨 64bit 边界
   当 `psdu_bit_cnt[5:0] == 62` 时，DUT 会先缓存 `bram_din[63]` 到 `last_bit`，然后将 `bram_addr` 加 1。

推荐 testbench 把 BRAM 建成一个本地数组，并用组合逻辑按 `bram_addr` 回读 `bram_din`。

---

## 6. 预期长度计算

为了让自检逻辑明确，建议 testbench 统一采用以下长度定义：

1. `PSDU_BIT_LEN = LENGTH_BYTES * 8`
2. `DATA_BITS_TOTAL = 16 + PSDU_BIT_LEN + 32 + 6`
3. `PAD_BITS = (N_DBPS - (DATA_BITS_TOTAL % N_DBPS)) % N_DBPS`
4. `ENC_HANDSHAKE_CYCLES = 24 + DATA_BITS_TOTAL + PAD_BITS`

其中：

1. `24` 对应 L-SIG 24bit。
2. `16` 对应 SERVICE。
3. `32` 对应 CRC。
4. `6` 对应 TAIL。

testbench 里建议同时统计：

1. `enc_valid_cycles`
2. `enc_handshake_cycles`
3. `enc_ilast_count`

其中真正用于判定长度的应是 `enc_handshake_cycles`。

---

## 7. 测试流程

建议按以下顺序执行：

1. 复位与空闲行为
2. 单帧基础发送
3. 背压暂停恢复
4. 跨 64bit BRAM 边界
5. 非整除 `N_DBPS` 的 PAD 场景
6. 恰好整除 `N_DBPS` 的边界场景
7. 连续两帧

如果前面的接口和边界用例未通过，不进入参考对拍。

---

## 8. 测试用例总表

| 编号 | 名称 | 目标 | 重点检查 |
|---|---|---|---|
| `TC-FSM1-001` | 复位与空闲 | 检查复位后输出是否稳定 | `enc_ivalid`、`enc_ilast`、`bram_addr`、未知态 |
| `TC-FSM1-002` | 单帧基础发送 | 检查最基本状态推进 | 状态顺序、长度统计、单次 `enc_ilast` |
| `TC-FSM1-003` | `enc_iready` 背压 | 检查暂停恢复行为 | 计数器冻结、输出不丢不重 |
| `TC-FSM1-004` | 跨 64bit BRAM 边界 | 检查 `last_bit` 路径 | `bram_addr` 递增、边界 bit 顺序 |
| `TC-FSM1-005` | 非整除 `N_DBPS` | 检查 PAD 收尾 | `PAD_BITS`、`enc_ilast` 边界 |
| `TC-FSM1-006` | 恰好整除 `N_DBPS` | 检查零 PAD 边界 | `TAIL/PAD` 切换、`enc_ilast` 时机 |
| `TC-FSM1-007` | 连续两帧 | 检查帧间独立性 | 第二帧不受第一帧污染 |

---

## 9. 详细测试用例

### TC-FSM1-001 复位与空闲

**目的**

1. 验证复位期间输出为已知状态。
2. 验证空闲时不会产生伪有效编码输出。

**激励步骤**

1. `arest=1` 持续 8 到 16 拍。
2. 释放 `arest`。
3. 保持 `phy_tx_start=0`、`enc_iready=1` 持续 16 到 32 拍。

**观测点**

1. `bram_addr`
2. `enc_ivalid`
3. `enc_ilast`
4. `enc_idata`

**通过标准**

1. 复位期间 `bram_addr == 0`。
2. 空闲期间 `enc_ivalid == 0`。
3. 空闲期间 `enc_ilast == 0`。
4. 观测窗口内不出现 `X/Z`。

### TC-FSM1-002 单帧基础发送

**目的**

1. 验证 `IDLE -> L_SIG -> SERVICE -> PSDU_DATA -> PSDU_CRC -> TAIL -> PAD -> IDLE` 的基本流程。
2. 验证单帧仅产生一次 `enc_ilast`。

**激励步骤**

1. 选择 1 组固定 `mcs`、`data_scram_seed` 和 payload。
2. `enc_iready` 全程保持为 1。
3. 给 `phy_tx_start` 一个单拍脉冲。
4. 抓取整帧 `enc_idata`、`enc_ivalid`、`enc_ilast`。

**观测点**

1. 状态机顺序
2. `enc_handshake_cycles`
3. `enc_ilast_count`
4. `bram_addr` 变化

**通过标准**

1. 状态按预期顺序推进且最终回到 `IDLE`。
2. `enc_ilast_count == 1`。
3. `enc_handshake_cycles == ENC_HANDSHAKE_CYCLES`。
4. `enc_ilast` 出现在最后一次 `enc_ivalid && enc_iready`。

### TC-FSM1-003 `enc_iready` 背压

**目的**

1. 验证下游反压时 `fsm1` 会暂停。
2. 验证恢复后编码流与无背压 baseline 一致。

**激励步骤**

1. 先运行一次无背压 baseline，保存整帧握手输出。
2. 重新复位。
3. 用同一组输入重新发送。
4. 在 `L_SIG`、`PSDU_DATA`、`PAD` 三个阶段各插入一段 3 到 8 拍的 `enc_iready=0`。

**观测点**

1. `FSM1_curr_state`
2. `plcp_bit_cnt`、`service_bit_cnt`、`psdu_bit_cnt`、`dbps_bit_cnt`
3. `enc_handshake_cycles`
4. 与 baseline 的逐拍握手输出序列

**通过标准**

1. `enc_iready=0` 期间状态和计数器保持不变。
2. 总握手长度不变。
3. 恢复后握手输出序列与 baseline 完全一致。
4. `enc_ilast` 仍然只出现一次。

### TC-FSM1-004 跨 64bit BRAM 边界

**目的**

1. 验证 `last_bit` 缓冲路径无错位。
2. 验证 `bram_addr` 在边界处递增正确。

**激励步骤**

1. 选择一个会跨越至少两个 64bit 数据字的 payload。
2. 将边界附近比特模式刻意做成易识别序列。
3. 例如让某个数据字的 `bit62=0`、`bit63=1`，下一个数据字的 `bit0=0`、`bit1=1`。
4. 全程保持 `enc_iready=1`。

**观测点**

1. `bram_addr` 递增时机
2. `psdu_bit_cnt[5:0]`
3. `last_bit`
4. 边界附近的握手输出序列

**通过标准**

1. `bram_addr` 只在预期边界递增。
2. 边界比特顺序与输入数据完全一致。
3. 不允许出现重复 bit 或跳过 bit。

### TC-FSM1-005 非整除 `N_DBPS`

**目的**

1. 验证需要补 PAD 时的长度计算。
2. 验证 `enc_ilast` 落在 PAD 末尾。

**激励步骤**

1. 选择一组 `mcs` 和 payload，使 `DATA_BITS_TOTAL % N_DBPS != 0`。
2. 发送单帧并记录长度。

**观测点**

1. `N_DBPS`
2. `PAD_BITS`
3. `dbps_bit_cnt`
4. `enc_ilast`

**通过标准**

1. `PAD` 状态持续拍数等于 `PAD_BITS`。
2. `enc_ilast` 只在最后一个 PAD 握手周期出现。
3. 整帧握手长度满足公式。

### TC-FSM1-006 恰好整除 `N_DBPS`

**目的**

1. 验证 `DATA_BITS_TOTAL % N_DBPS == 0` 的临界场景。
2. 检查 `TAIL` 与 `PAD` 交界是否存在 off-by-one。

**激励步骤**

1. 选择一组 `mcs` 和 payload，使 `DATA_BITS_TOTAL % N_DBPS == 0`。
2. 发送单帧并记录 `TAIL`、`PAD`、`enc_ilast` 的相对位置。

**观测点**

1. `FSM1_curr_state`
2. `dbps_bit_cnt`
3. `enc_handshake_cycles`
4. `enc_ilast`

**通过标准**

1. 不出现额外多出的握手周期。
2. `enc_ilast` 时机与长度公式一致。
3. 该用例与 `TC-FSM1-005` 一起，能把 PAD 边界问题区分出来。

### TC-FSM1-007 连续两帧

**目的**

1. 验证一帧结束后状态能回到初态。
2. 验证第二帧不受第一帧内部寄存器污染。

**激励步骤**

1. 发送第一帧，等待回到 `IDLE`。
2. 不重新编译 testbench，重新装载第二组输入。
3. 再次给 `phy_tx_start` 单拍脉冲。

**观测点**

1. 两帧各自的 `enc_handshake_cycles`
2. 两帧各自的 `enc_ilast_count`
3. 第二帧起始时的 `bram_addr`、计数器和状态

**通过标准**

1. 两帧都各自产生一次 `enc_ilast`。
2. 第二帧起始前状态已回到 `IDLE`。
3. 第二帧长度和输出序列只由第二帧输入决定。

## 10. 建议观测信号

除顶层端口外，建议 testbench 直接观察以下内部寄存器：

1. `dut.FSM1_curr_state`
2. `dut.FSM1_next_state`
3. `dut.plcp_bit_cnt`
4. `dut.service_bit_cnt`
5. `dut.crc_bit_cnt`
6. `dut.psdu_bit_cnt`
7. `dut.dbps_bit_cnt`
8. `dut.PSDU_BIT_LEN`
9. `dut.last_bit`

这些信号不应作为正式接口依赖，但非常适合作为 white-box 自检点。

---

## 11. Testbench 组织建议

结合 `testbench编写指南.md`，建议 `OpenTxWiFi/hw/ip/tx_phy/test/tx_fsm1_bb_gen_tb.v` 采用以下结构：

1. 一个主 tb 文件，对应多个 testcase。
2. 用 `parameter integer TESTCASE = 0;` 调度用例。
3. 保留统一的 `record_fail`、`start_case`、`finish_case`。
4. 将 BRAM 装载、启动脉冲、背压插入、输出抓取分别写成独立 task。
5. 输出统计按 `enc_ivalid && enc_iready` 采样，不按 `enc_ivalid` 单独计数。

建议至少准备以下公共 task：

1. `apply_reset_cycles`
2. `load_header_word`
3. `load_psdu_words`
4. `pulse_phy_tx_start`
5. `drive_backpressure_pattern`
6. `capture_enc_stream`
7. `check_frame_length`
8. `check_last_position`

---

## 12. 结果记录要求

每个 testcase 至少记录以下内容：

1. 测试编号
2. `mcs`
3. `LENGTH_BYTES`
4. `data_scram_seed`
5. `enc_handshake_cycles`
6. `enc_ilast_count`
7. `bram_addr` 最大值
8. 通过或失败

如果失败，日志至少要打印：

1. 失败所在 testcase
2. 当前 cycle
3. 当前状态和关键计数器
4. 期望值与实际值

---

## 13. 退出条件

满足以下条件，可认为 `tx_fsm1_bb_gen` 通过当前阶段仿真验证：

1. `TC-FSM1-001` 到 `TC-FSM1-007` 全部通过。
2. 所有用例中均未发现 `X/Z`、握手死锁、边界错位和重复 `enc_ilast`。
3. `enc_handshake_cycles`、`enc_ilast` 和 `bram_addr` 行为可被 testcase 稳定复现。
