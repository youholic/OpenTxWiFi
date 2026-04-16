# fsm2 仿真测试用例

## 1. 文档说明

本文档用于定义 `OpenTxWiFi/hw/ip/tx_phy/src/tx_fsm2_mod_ifft.v` 中 `tx_fsm2_mod_ifft` 模块的仿真测试范围、测试用例和通过标准。

本用例文档基于以下已有设计资料整理：

1. `personal_file/plan/TX PHY 仿真测试设计.md`
2. `personal_file/plan/dot11_tx 重构设计.md`
3. `personal_file/plan/IFFT 仿真测试用例.md`
4. `personal_file/notes/testbench编写指南.md`

本文档聚焦 `fsm2` 自身，不覆盖 `fsm1` 的比特流生成，也不覆盖 `fsm3` 的前导码与 IQ 输出拼接。

---

## 2. DUT 信息

- 模块名：`tx_fsm2_mod_ifft`
- 源码路径：`OpenTxWiFi/hw/ip/tx_phy/src/tx_fsm2_mod_ifft.v`
- 对应职责：打孔、交织、调制、导频/DC/保护子载波插入、64 点 IFFT，以及 `pkt_fifo`/`cp_fifo` 写入
- 上游接口：`enc_ovalid`、`enc_odata[1:0]`、`enc_olast`、`enc_oready`
- 下游接口：`pkt_ivalid`、`pkt_ilast`、`cp_ivalid`、`pkt_cp_idata`

顶层接口如下：

```verilog
module tx_fsm2_mod_ifft (
    input   wire        clk,
    input   wire        arest,

    input   wire [3:0]  mcs,

    input   wire        enc_ovalid,
    input   wire [1:0]  enc_odata,
    input   wire        enc_olast,
    output  wire        enc_oready,

    input   wire [7:0]  pkt_space,
    input   wire        pkt_iready,
    output  wire        pkt_ivalid,
    output  wire        pkt_ilast,

    input   wire [5:0]  cp_space,
    input   wire        cp_iready,
    output  wire        cp_ivalid,
    output  wire [31:0] pkt_cp_idata
);
```

模块内部状态为：

1. `PUNC_INTERLV`
2. `PILOT_DC_SB`
3. `MOD_IFFT_INPUT`
4. `RESET`

---

## 3. 测试目标

本模块仿真需要确认以下内容：

1. `enc_ovalid/enc_oready` 握手能正确推进 `PUNC_INTERLV` 状态。
2. 第一 OFDM 符号固定按 Legacy L-SIG 的 6 Mbps 路径处理。
3. 第二个及之后的 OFDM 符号能切换到 `mcs` 对应的 `N_BPSC/N_DBPS`。
4. `pkt_space` 和 `cp_space` 不足时，`enc_oready` 会拉低，状态机暂停而不是错位。
5. 每个 OFDM 符号能产生 64 个 `pkt_ivalid` 和 16 个 `cp_ivalid`。
6. `pkt_ilast` 只在最后一个 OFDM 符号的最后一个 IQ 样点出现一次。
7. `enc_olast` 能正确锁存到 `enc_olast_reg`，并驱动最终 `pkt_ilast`。
8. `ifft_sdf_64` 与本模块的拼接关系无明显结构性偏差。

---

## 4. 测试重点与风险点

结合 `TX PHY 仿真测试设计.md` 和 `dot11_tx 重构设计.md`，`fsm2` 当前最值得优先覆盖的风险点如下：

1. 第一 OFDM 符号的 `dbps_size` 被固定为 `24`，很容易与后续符号的实际 `mcs` 混淆。
2. `enc_oready` 同时依赖 `pkt_space > 63`、`cp_space > 15`、`dbps_puc_done` 和状态机位置，握手边界容易错。
3. `enc_olast_reg` 在 `PUNC_INTERLV` 中锁存后不会自行清零，最终收尾强依赖复位。
4. `pkt_ilast` 依赖 `ifft_o_sync_cnt`、`last_sym_idx`、`ifft_o_iq_cnt` 三者配合，存在 off-by-one 风险。
5. `cp_ivalid` 只在 `ifft_o_iq_cnt >= 48` 时有效，极易出现 15/16/17 点边界错误。
6. `pkt_iready`、`cp_iready` 当前并未参与本模块内部控制，测试时应明确以 `pkt_space/cp_space` 为主要回压手段。

---

## 5. 输入组织约定

建议 testbench 将 `fsm2` 的输入分成两类：

1. 合成刺激
   直接手工构造 `enc_odata[1:0]` 序列，用于验证状态推进、回压和 `pkt_ilast` 边界。

2. 真实刺激
   复用 `fsm1` 已抓取到的编码输出序列，作为 `fsm2` 的输入参考流，用于更真实的模块联调。

推荐约定如下：

1. 所有输入按 `enc_ovalid && enc_oready` 握手送入。
2. `enc_olast` 只在最后一个编码单元上拉高一次。
3. `pkt_space` 和 `cp_space` 缺省给足。
4. 需要测试回压时，优先修改 `pkt_space/cp_space`，而不是依赖 `pkt_iready/cp_iready`。

---

## 6. 预期长度与统计

对 `fsm2` 来说，最关键的不是比特值完全手算，而是结构长度正确。建议 testbench 统一统计：

1. `enc_handshake_count`
2. `pkt_valid_count`
3. `cp_valid_count`
4. `pkt_ilast_count`
5. `ifft_sync_count`
6. `ofdm_symbol_count`

如果输入一共形成 `S` 个 OFDM 符号，则期望：

1. `pkt_valid_count = 64 * S`
2. `cp_valid_count = 16 * S`
3. `pkt_ilast_count = 1`
4. `ifft_sync_count = S`

---

## 7. 测试流程

建议按以下顺序执行：

1. 复位与空闲行为
2. 单符号基础发送
3. 多符号发送
4. `pkt_space/cp_space` 回压
5. `enc_olast` 收尾
6. 第一符号与后续符号速率差异

---

## 8. 测试用例总表

| 编号 | 名称 | 目标 | 重点检查 |
|---|---|---|---|
| `TC-FSM2-001` | 复位与空闲 | 检查复位后状态和输出是否稳定 | `enc_oready`、`pkt_ivalid`、`cp_ivalid`、未知态 |
| `TC-FSM2-002` | 单符号基础发送 | 检查最基本路径 | 1 个符号、64 点 `pkt`、16 点 `cp` |
| `TC-FSM2-003` | 多符号发送 | 检查连续符号形成 | `ifft_o_sync` 次数、总长度、符号独立性 |
| `TC-FSM2-004` | FIFO 空间回压 | 检查 `pkt_space/cp_space` 回压 | `enc_oready` 拉低、状态冻结、恢复后继续 |
| `TC-FSM2-005` | `enc_olast` 收尾 | 检查最后一符号边界 | `enc_olast_reg`、`last_sym_idx`、`pkt_ilast` |
| `TC-FSM2-006` | 首符号/后续符号速率切换 | 检查第一符号固定 6 Mbps 路径 | `dbps_size`、`N_BPSC/N_DBPS`、第二符号切换 |

---

## 9. 详细测试用例

### TC-FSM2-001 复位与空闲

**目的**

1. 验证复位后 FSM2 回到 `PUNC_INTERLV`。
2. 验证空闲时不会无故发出 `pkt_ivalid/cp_ivalid`。

**激励步骤**

1. `arest=1` 持续 8 到 16 拍。
2. 释放 `arest`。
3. 保持 `enc_ovalid=0`、`pkt_space` 和 `cp_space` 给足，持续 16 到 32 拍。

**观测点**

1. `FSM2_curr_state`
2. `enc_oready`
3. `pkt_ivalid`
4. `cp_ivalid`

**通过标准**

1. 复位后状态回到 `PUNC_INTERLV`。
2. 空闲期间 `pkt_ivalid=0`。
3. 空闲期间 `cp_ivalid=0`。
4. 关键输出无 `X/Z`。

### TC-FSM2-002 单符号基础发送

**目的**

1. 验证最基本的打孔、调制、IFFT 到 `pkt/cp` 输出闭环。
2. 验证单个 OFDM 符号的长度正确。

**激励步骤**

1. 构造 1 个刚好形成单符号的编码输入向量。
2. `enc_ovalid=1` 按握手送完。
3. 在最后一个编码单元上拉高 `enc_olast`。
4. `pkt_space` 和 `cp_space` 全程给足。

**观测点**

1. `pkt_valid_count`
2. `cp_valid_count`
3. `pkt_ilast_count`
4. `ifft_o_sync`

**通过标准**

1. 恰好输出 64 个 `pkt_ivalid`。
2. 恰好输出 16 个 `cp_ivalid`。
3. `pkt_ilast` 只出现一次。
4. `ifft_o_sync` 恰好出现一次。

### TC-FSM2-003 多符号发送

**目的**

1. 验证多符号连续形成能力。
2. 验证符号间不会互相污染。

**激励步骤**

1. 构造足以形成 2 到 3 个 OFDM 符号的编码输入流。
2. 仅在最后一个编码单元上拉高 `enc_olast`。
3. 维持 `pkt_space/cp_space` 充足。

**观测点**

1. `ifft_sync_count`
2. `pkt_valid_count`
3. `cp_valid_count`
4. `ofdm_cnt`

**通过标准**

1. `ifft_sync_count` 与预期符号数一致。
2. `pkt_valid_count = 64 * S`。
3. `cp_valid_count = 16 * S`。
4. 只有最后一个符号末尾出现 `pkt_ilast`。

### TC-FSM2-004 FIFO 空间回压

**目的**

1. 验证 `pkt_space` 或 `cp_space` 不足时，FSM2 会暂停读取上游编码流。
2. 验证恢复后不会丢符号或错位。

**激励步骤**

1. 先运行一次无回压 baseline。
2. 再用同一组输入重复发送。
3. 在 `PUNC_INTERLV` 阶段把 `pkt_space` 拉到 `63` 或把 `cp_space` 拉到 `15`。
4. 维持若干拍后再恢复。

**观测点**

1. `enc_oready`
2. `dbps_cnt`
3. `enc_pos`
4. baseline 与回压后的输出长度

**通过标准**

1. 空间不足时 `enc_oready=0`。
2. `dbps_cnt/enc_pos` 在暂停期间保持不变。
3. 恢复后总输出长度不变。
4. 最终 `pkt_ilast` 位置不提前、不丢失。

### TC-FSM2-005 `enc_olast` 收尾

**目的**

1. 验证 `enc_olast` 能正确锁存到 `enc_olast_reg`。
2. 验证最后一符号索引和 `pkt_ilast` 边界一致。

**激励步骤**

1. 构造 2 个或以上 OFDM 符号长度的输入流。
2. 仅最后一个编码单元 `enc_olast=1`。
3. 输出抓取直到 `pkt_ilast`。

**观测点**

1. `enc_olast_reg`
2. `last_sym_idx`
3. `last_sym_captured`
4. `pkt_ilast`

**通过标准**

1. `enc_olast_reg` 在帧尾前后行为符合预期。
2. `last_sym_idx` 与最后一个 `ifft_o_sync` 对应的符号编号一致。
3. `pkt_ilast` 只在最后一符号第 64 个样点出现。

### TC-FSM2-006 首符号与后续符号速率切换

**目的**

1. 验证首符号固定走 Legacy L-SIG 的 6 Mbps 路径。
2. 验证第二符号起切换到用户配置的 `mcs`。

**激励步骤**

1. 选择一个非 6 Mbps 的 `mcs`，例如 QPSK 或 16-QAM 档位。
2. 构造至少 2 个符号的输入流。
3. 发送并观察符号边界前后内部参数。

**观测点**

1. `dbps_size`
2. `N_BPSC`
3. `N_DBPS`
4. `ofdm_cnt`

**通过标准**

1. `ofdm_cnt == 0` 的首符号按 `24` bit 路径处理。
2. `ofdm_cnt > 0` 后切换到实际 `mcs` 对应参数。
3. 切换过程中不出现额外空拍或错位。

## 10. 建议观测信号

除顶层端口外，建议 testbench 直接观察以下内部寄存器：

1. `dut.FSM2_curr_state`
2. `dut.FSM2_next_state`
3. `dut.ofdm_cnt`
4. `dut.dbps_cnt`
5. `dut.iq_cnt`
6. `dut.enc_olast_reg`
7. `dut.enc_pos`
8. `dut.ifft_ce`
9. `dut.mod_addr`
10. `dut.ifft_o_sync_cnt`
11. `dut.ifft_o_iq_cnt`
12. `dut.last_sym_idx`
13. `dut.last_sym_captured`

这些信号不应作为正式接口依赖，但很适合作为 white-box 自检点。

---

## 11. Testbench 组织建议

结合 `testbench编写指南.md`，建议 `OpenTxWiFi/hw/ip/tx_phy/test/tx_fsm2_mod_ifft_tb.v` 采用以下结构：

1. 一个主 tb 文件，对应多个 testcase。
2. 用 `parameter integer TESTCASE = 0;` 调度用例。
3. 统一保留 `record_fail`、`start_case`、`finish_case`。
4. 将编码流装载、握手驱动、输出抓取、结果检查分成独立 task。
5. 复用 `ifft_sdf_64_tb.v` 的 baseline 对比思路。

建议至少准备以下公共 task：

1. `apply_reset_cycles`
2. `hold_idle_cycles`
3. `load_enc_stream_case_a`
4. `load_enc_stream_case_b`
5. `drive_enc_stream`
6. `capture_pkt_stream`
7. `capture_cp_stream`
8. `check_symbol_lengths`
9. `check_pkt_ilast_position`

---

## 12. 结果记录要求

每个 testcase 至少记录以下内容：

1. 测试编号
2. `mcs`
3. 输入编码流长度
4. `pkt_valid_count`
5. `cp_valid_count`
6. `pkt_ilast_count`
7. `ifft_sync_count`
8. 通过或失败

如果失败，日志至少要打印：

1. 失败 testcase
2. 当前 cycle
3. 当前状态和关键计数器
4. 期望值与实际值

---

## 13. 退出条件

满足以下条件，可认为 `tx_fsm2_mod_ifft` 通过当前阶段仿真验证：

1. `TC-FSM2-001` 到 `TC-FSM2-006` 全部通过。
2. 所有用例中均未发现 `X/Z`、握手死锁、符号边界错误和重复 `pkt_ilast`。
3. 每个 OFDM 符号都能稳定形成 `64 pkt + 16 cp` 结构。
