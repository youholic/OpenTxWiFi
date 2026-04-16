# dot11_tx 重构设计

## 1. 文档定位

本文档是 `OpenTxWiFi/hw/ip` 下 TX PHY 重构版本的设计文档，用于说明：

1. 重构后的整体架构与模块边界。
2. 与 `openwifi-hw/ip/openofdm_tx/src/dot11_tx.v` 的功能对应关系。
3. 已重构基础子模块在 TX 链路中的角色。
4. Legacy TX 路径下的数据流、FIFO 组织与接口语义。

---

## 2. 设计目标与边界

本次 TX PHY 重构面向 Zynq 7010 这类资源紧张平台，目标不是完整复刻 openwifi 的全部 TX 功能，而是在保留核心处理语义的前提下，构建一个：

1. 面向 **802.11a Legacy TX** 的可运行数据链路。
2. 便于阅读、替换、仿真与资源裁剪的模块化实现。
3. 以 `valid/ready/last` 为模块边界的可组合式架构。
4. 后续可以继续扩展到 HT 路径的稳定基础版本。

当前设计边界如下：

1. 只覆盖 Legacy TX 主路径。
2. 不包含 HT-SIG、HT-STF、HT-LTF、短 GI 与 HT 子载波布局。
3. 顶层输出为打包的 32-bit IQ 流，而不是 openwifi 的 `result_i/result_q` 拆分接口。
4. 采用单帧事务式运行方式，不设计跨帧深流水缓冲体系。

---

## 3. 总体架构

重构后的 TX PHY 按职责拆分为三段状态机和若干可复用基础模块。与 openwifi 将大部分逻辑集中在 `dot11_tx.v` 不同，当前版本将：

1. 位流构造与编码。
2. 打孔/交织/调制/IFFT。
3. 前导码与时域 IQ 送出。

拆分为三个主模块，并通过三组 FIFO 显式解耦。

### 3.1 系统总体概览

```mermaid
graph TD
    SRC[BRAM / DMA 数据源] --> FSM1

    subgraph GEN["位流生成域"]
        FSM1[tx_fsm1_bb_gen]
        CRC[crc32_serial]
        SCRAM[scram_serial]
        ENC[encode]
        FSM1 --> CRC
        CRC --> SCRAM
        SCRAM --> ENC
    end

    ENC --> FIFO_ENC[enc_fifo<br/>2-bit AXI-Stream FIFO]

    subgraph MOD["调制与 IFFT 域"]
        FSM2[tx_fsm2_mod_ifft]
        LUT[punc_interlv_lut]
        MAP[modulation]
        IFFT[ifft64_sdf]
        S64[ifft_stage LGSPAN=5]
        S32[ifft_stage LGSPAN=4]
        S16[ifft_stage LGSPAN=3]
        S8[ifft_stage LGSPAN=2]
        S4[ifft_stage_4]
        S2[ifft_stage_2]
        BR[ifft_bitreverse]
        RND[ifft_convround]
        FSM2 --> LUT
        LUT --> MAP
        MAP --> IFFT
        IFFT --> S64 --> S32 --> S16 --> S8 --> S4 --> S2 --> BR
        S64 -.量化.-> RND
        S32 -.量化.-> RND
        S16 -.量化.-> RND
        S8 -.量化.-> RND
        S4 -.量化.-> RND
        S2 -.量化.-> RND
    end

    FIFO_ENC --> FSM2
    FSM2 --> FIFO_PKT[pkt_fifo<br/>32-bit AXI-Stream FIFO]
    FSM2 --> FIFO_CP[cp_fifo<br/>32-bit AXI-Stream FIFO]

    subgraph OUT["前导码与输出域"]
        FSM3[tx_fsm3_rf_out]
        STF[l_stf_rom]
        LTF[l_ltf_rom]
        STF --> FSM3
        LTF --> FSM3
    end

    FIFO_PKT --> FSM3
    FIFO_CP --> FSM3
    FSM3 --> IQ[tx_iq_idata / tx_iq_ivalid]
```

### 3.2 顶层结构

重构顶层由 `tx_top.v` 负责装配：

1. `tx_fsm1_bb_gen`
2. `enc_fifo`
3. `tx_fsm2_mod_ifft`
4. `pkt_fifo`
5. `cp_fifo`
6. `tx_fsm3_rf_out`

顶层本身不再承担复杂的跨阶段控制逻辑，职责仅为：

1. 连接三段主状态机。
2. 暴露外部启动、配置、BRAM 输入和 IQ 输出接口。
3. 提供模块间 FIFO 解耦。

---

## 4. 与 openwifi `dot11_tx` 的架构对比

### 4.1 总体差异

| 维度 | openwifi `dot11_tx` | 重构版本 |
|---|---|---|
| 代码组织 | 单文件聚合 FSM1/FSM2/FSM3 与大部分数据路径 | 拆为 `tx_fsm1_bb_gen`、`tx_fsm2_mod_ifft`、`tx_fsm3_rf_out`、`tx_top` |
| 支持制式 | Legacy + HT | 当前仅 Legacy |
| 内部耦合 | 多个状态机共享全局计数器、包型和符号统计 | 模块间以 FIFO 和流接口显式解耦 |
| 帧结束判定 | 依赖全局采样计数与 `nof_iq2send` | FSM2 用 `pkt_ilast` 标记，FSM3 用 `pkt_olast` 收尾 |
| IFFT 组织 | `ifftmain` + `fftstage` + `hwbfly` 的 SDC 链 | `ifft64_sdf` + 分级 SDF stage |
| 输出接口 | `result_i`/`result_q`/`result_iq_valid` | `tx_iq_idata[31:0]`/`tx_iq_ivalid` |
| 重置风格 | `phy_tx_arest | FSM3_reset` 形成内部 `reset_int` | 外部统一 `arest` 驱动，按事务式单帧运行 |

### 4.2 状态机映射关系

| openwifi | 重构版本 | 说明 |
|---|---|---|
| `state1 + state11` | `tx_fsm1_bb_gen` | 负责 Legacy L-SIG 与 DATA 比特链路 |
| `state2` | `tx_fsm2_mod_ifft` | 负责打孔、交织、调制、IFFT 和 IQ 分流 |
| `state3` | `tx_fsm3_rf_out` | 负责 Legacy 前导码输出与时域 IQ 拼接送出 |

### 4.3 数据路径映射关系

| openwifi 中的路径 | 重构后的路径 |
|---|---|
| `bits_enc_fifo` 内嵌在 `dot11_tx.v` 中 | `tx_fsm1_bb_gen -> enc_fifo -> tx_fsm2_mod_ifft` |
| `pkt_fifo`、`CP_fifo` 内嵌在 `dot11_tx.v` 中 | `tx_fsm2_mod_ifft -> pkt_fifo/cp_fifo -> tx_fsm3_rf_out` |
| `l_stf_rom/l_ltf_rom` 由 `state3` 直接使用 | `tx_fsm3_rf_out` 直接驱动本地 ROM |
| `result_i/result_q` 输出 | `tx_iq_idata[31:0]` 打包输出 |

---

## 5. 主功能模块设计

### 5.1 `tx_fsm1_bb_gen`

`tx_fsm1_bb_gen` 对应 openwifi `dot11_tx` 中 Legacy 包的位流构造与编码部分，负责：

1. 读取输入配置与 `bram_din`。
2. 生成 L-SIG。
3. 生成 SERVICE、PSDU、CRC、TAIL、PAD 对应的串行比特流。
4. 驱动 CRC32、扰码与卷积编码子模块。
5. 输出 `enc_idata`、`enc_ivalid`、`enc_ilast` 给 `enc_fifo`。

当前状态组织为：

1. `IDLE`
2. `L_SIG`
3. `SERVICE`
4. `PSDU_DATA`
5. `PSDU_CRC`
6. `TAIL`
7. `PAD`

其设计重点在于：

1. 只保留 Legacy 速率路径。
2. 用 `enc_ilast` 显式标记整帧边界。
3. 将原来集中在 `dot11_tx.v` 中的 CRC、扰码、编码链拆为独立子模块调用。

### 5.2 `tx_fsm2_mod_ifft`

`tx_fsm2_mod_ifft` 对应 openwifi 的 `state2` 和 IFFT 前级数据路径，负责：

1. 从 `enc_fifo` 读取编码比特。
2. 使用 `punc_interlv_lut` 完成交织和打孔寻址。
3. 使用 `modulation` 完成星座映射。
4. 插入导频、DC 和 NULL 子载波。
5. 驱动 `ifft64_sdf` 生成 64 点时域 IQ。
6. 将时域输出同时分流为 `pkt_fifo` 和 `cp_fifo`。
7. 用 `pkt_ilast` 标记整帧最后一个时域数据采样。

当前状态组织为：

1. `PUNC_INTERLV`
2. `PILOT_DC_SB`
3. `MOD_IFFT_INPUT`
4. `RESET`

相对 openwifi，该模块有两个重要设计变化：

1. 不再支持 HT 子载波布局和 HT pilot 分支。
2. 不再依赖全局 OFDM 总符号数来通知 FSM3 结束，而是通过 `pkt_ilast` 显式透传帧尾。

### 5.3 `tx_fsm3_rf_out`

`tx_fsm3_rf_out` 对应 openwifi 中 `state3` 的 Legacy 输出部分，负责：

1. 在启动后优先输出 L-STF。
2. 再输出 L-LTF。
3. 然后在每个 OFDM 符号前输出 16 个 CP 采样。
4. 再输出 64 个时域数据采样。
5. 在接收到 `pkt_olast` 的最终采样后拉高 `phy_tx_done`。

当前状态组织为：

1. `IDLE`
2. `L_STF`
3. `L_LTF`
4. `CP_DATA`
5. `PKT_DATA`

该模块的关键设计点是：

1. 与 openwifi 的 Legacy FSM3 保持相同的前导码输出顺序。
2. 用 `pkt_olast` 代替 openwifi 中的全局采样计数收尾方式。
3. 明确把 `ready/valid` 绑定到 `cp_fifo`、`pkt_fifo` 的真实握手上。

---

## 6. 基础子模块重构设计

本次 TX 重构不止重构了三段主状态机，也对若干基础子模块做了替换或独立实现。这些模块虽然不直接暴露为顶层状态机，但它们决定了整个 TX PHY 的资源特征与可移植性。

### 6.1 IFFT 模块

IFFT 模块设计详见 [`IFFT设计.md`](e:/opentx/personal_file/plan/IFFT设计.md)。

当前 TX 重构中使用的是 `ifft64_sdf`，它替代 openwifi 中的：

1. `ifftmain`
2. `fftstage`
3. `hwbfly`

对应关系如下：

| openwifi | 重构版本 |
|---|---|
| SDC 级联 IFFT | SDF 级联 IFFT |
| `ifftmain` 顶层 | `ifft64_sdf` |
| 通用 `fftstage` | `ifft_stage` |
| 末级结构 | `ifft_stage_4`、`ifft_stage_2` |
| 输出重排 | `ifft_bitreverse` |
| 量化截断 | `ifft_convround` |

采用 SDF 的主要原因是：

1. 每级只需要单延迟反馈存储，存储量约为 SDC 的一半。
2. 控制逻辑更简单，适合 64 点固定规模 IFFT。
3. 更适合 Zynq 7010 的 LUTRAM/小规模 RAM 资源约束。

### 6.2 CRC32 模块

`crc32_serial.v` 是针对 TX 比特流串行处理场景实现的 CRC32 模块，负责：

1. 以 1 bit/clk 的方式更新 CRC 状态。
2. 使用 LSB-first 反转多项式 `0xEDB88320`。
3. 在 FSM1 的 `PSDU_DATA` 阶段逐比特吸收输入数据。
4. 在 `PSDU_CRC` 阶段将最终 CRC 比特流送入后续扰码/编码链路。

相对 openwifi 中的 nibble 级 CRC 模块，该实现更适合当前 FSM1 的串行比特节拍。

### 6.3 扰码模块

`scram_serial.v` 是串行扰码模块，负责：

1. 使用 7 bit 初始种子 `init_scram_state`。
2. 每个 `enable` 周期更新一次 LFSR。
3. 按 `x^7 + x^4 + 1` 风格生成扰码反馈。
4. 与 FSM1 串行比特节拍完全匹配。

它的设计目标不是兼容 openwifi 的原始实现结构，而是匹配当前 `tx_fsm1_bb_gen` 的逐比特流水组织。

### 6.4 卷积编码模块

`encode.v` 负责将串行输入比特编码为 2-bit 输出。该模块位于 FSM1 内部调用链中，承担：

1. Legacy 路径 1/2 卷积编码。
2. 生成供 `enc_fifo` 写入的双比特编码输出。

在当前重构中，它与 `crc32_serial.v`、`scram_serial.v` 一起构成 FSM1 的基础处理链。

### 6.5 前导码 ROM 模块

Legacy 前导码由以下两个 ROM 提供：

1. `l_stf_rom.v`
2. `l_ltf_rom.v`

设计原则是：

1. 前导码与 FSM3 解耦，FSM3 只负责读取和输出。
2. 前导码内容不内嵌在大状态机中，便于后续替换或重新生成。
3. 若后续 IFFT 量化策略需要完全重新闭环，可独立重生成 ROM 内容，不影响 FSM3 主结构。

---

## 7. FIFO 与模块间接口设计

重构后最重要的变化之一，是把 openwifi 内部的隐式流水关系改成显式 FIFO 边界。

### 7.1 `enc_fifo`

位于 FSM1 与 FSM2 之间，用于传递编码后的 2-bit 比特流。

接口语义如下：

| 信号 | 方向 | 含义 |
|---|---|---|
| `enc_ivalid` | FSM1 → FIFO | 当前编码输出有效 |
| `enc_idata[1:0]` | FSM1 → FIFO | 编码结果 |
| `enc_ilast` | FSM1 → FIFO | 整帧最后一个编码输出 |
| `enc_iready` | FIFO → FSM1 | 允许 FSM1 继续写入 |
| `enc_ovalid` | FIFO → FSM2 | FIFO 中有可读编码比特 |
| `enc_odata[1:0]` | FIFO → FSM2 | FSM2 读取的编码比特 |
| `enc_olast` | FIFO → FSM2 | 帧尾透传 |
| `enc_oready` | FSM2 → FIFO | FSM2 读取完成一个有效单元 |

### 7.2 `pkt_fifo`

位于 FSM2 与 FSM3 之间，用于缓存每个 OFDM 符号的 64 个时域采样。

其设计意义是：

1. 让 FSM3 在输出前导码期间，FSM2 仍可预先计算后续 OFDM 符号。
2. 将 IFFT 输出和最终发送节拍解耦。
3. 作为 `pkt_ilast`/`pkt_olast` 的边界透传路径。

### 7.3 `cp_fifo`

位于 FSM2 与 FSM3 之间，用于缓存每个 OFDM 符号的后 16 个采样，供 FSM3 作为 CP 输出。

设计意义是：

1. 避免 FSM3 对 `pkt_fifo` 做随机访问。
2. 让 CP 拼接从“地址回绕读取问题”变成“额外 FIFO 顺序读取问题”。
3. 明确形成 `CP 16 点 + DATA 64 点` 的发送节拍结构。

### 7.4 与 openwifi 的接口理念差异

openwifi 的原始设计将这些数据路径和统计逻辑紧耦合在一个大模块中。重构后，FIFO 的作用不只是缓存，更是：

1. 明确边界。
2. 承载帧尾标记。
3. 屏蔽上下游实现细节。
4. 为单模块替换提供稳定接口。

---

## 8. Legacy TX 数据流

重构后，Legacy TX 主路径可抽象为：

```text
输入参数与 BRAM 数据
-> L-SIG / SERVICE / PSDU / CRC / TAIL / PAD 比特生成
-> 扰码
-> 卷积编码
-> enc_fifo
-> 打孔与交织
-> 星座映射
-> 导频/DC/NULL 插入
-> 64 点 IFFT
-> pkt_fifo / cp_fifo
-> L-STF / L-LTF / CP / DATA 时域拼接
-> 打包 IQ 输出
```

按阶段理解如下：

1. FSM1 负责“把 MAC/BRAM 内容变成可发送编码比特”。
2. FSM2 负责“把编码比特变成时域 OFDM 采样”。
3. FSM3 负责“把前导码、CP 和数据拼成真正可送出的 IQ 流”。

---

## 9. 资源与实现取向

### 9.1 设计取向

本重构版本的设计取向与 openwifi 不同，重点不是保持功能全集，而是：

1. 优先构建 Legacy 闭环。
2. 优先做结构拆分与资源裁剪。
3. 优先让每段模块可单独仿真、单独替换。

### 9.2 FIFO 深度策略

对比 openwifi 的原始深度：

1. `bits_enc_fifo`：1024
2. `pkt_fifo`：256
3. `CP_fifo`：64

当前重构的资源裁剪策略是：

1. `pkt_fifo` 仍保持较大深度，避免前导码发送期间上游停顿。
2. `enc_fifo` 和 `cp_fifo` 可以进一步朝 LUTRAM 方向压缩。
3. 资源裁剪优先建立在 Legacy-only 路径稳定后，而不是与功能扩展并行推进。

---

## 10. 设计取舍说明

### 10.1 为什么不继续沿用 openwifi 的单文件组织

1. 单文件内三个状态机共用状态变量，调试与替换成本高。
2. 资源优化时难以判断每段逻辑的独立代价。
3. Legacy-only 与 HT 扩展难以并行演进。

### 10.2 为什么 FSM3 改为用 `pkt_olast` 收尾

1. `pkt_olast` 是天然的帧尾事件。
2. 可以去掉对 `pkt_iq_sent`、`CP_iq_sent`、`nof_iq2send` 的依赖。
3. 更适合模块化结构中的单向数据流边界。

### 10.3 为什么 IFFT 单独重构

1. IFFT 是 TX 链路中资源和时序的核心瓶颈之一。
2. openwifi 的 SDC 实现对当前目标平台并不优。
3. SDF 版本更适合 64 点固定规模与 Legacy-only 场景。

### 10.4 为什么把 CRC32、扰码等也独立出来

1. 让 FSM1 只负责控制流程，而不是同时承载所有基础运算细节。
2. 这些基础模块可以在后续 RX/TX 其他链路中复用。
3. 独立模块更利于单元测试。

---

## 11. 附录 A：当前完成状态

本节属于阶段性附录，后续可删除。

### 11.1 已完成项

1. 已完成 `tx_fsm1_bb_gen`、`tx_fsm2_mod_ifft`、`tx_fsm3_rf_out`、`tx_top` 的拆分与顶层装配。
2. 已完成 `crc32_serial.v`、`scram_serial.v`、`encode.v` 在 FSM1 中的调用链组织。
3. 已完成 `ifft64_sdf`、`ifft_stage`、`ifft_stage_4`、`ifft_stage_2`、`ifft_bitreverse`、`ifft_convround` 的落地。
4. 已完成 Legacy 前导码 ROM 与 FSM3 的对接。
5. 已完成 `enc_fifo`、`pkt_fifo`、`cp_fifo` 的模块间边界搭建。

### 11.2 当前未覆盖项

1. HT 包型识别与 HT 前导码路径。
2. `phy_tx_started` 输出。
3. 与 openwifi 原始拆分输出接口的兼容层。
4. 基于 HT 路径的 `nof_iq2send` 类总采样统计机制。

---

## 12. 附录 B：验证建议

本节属于工程验证附录，后续可删除。

建议后续验证按三层推进：

1. 模块级仿真：
   分别验证 `tx_fsm1_bb_gen`、`tx_fsm2_mod_ifft`、`tx_fsm3_rf_out`、`ifft64_sdf`。
2. 帧级联调：
   用 `tx_top` 驱动完整 Legacy 帧，检查前导码、CP 和 OFDM 数据段长度。
3. 与 openwifi 对拍：
   在相同 `mcs`、`data_scram_seed`、`bram_din` 输入下，对比编码流、IQ 流与收尾时序。

推荐优先覆盖：

1. `tx_iq_iready` 拉低的背压场景。
2. `pkt_fifo`/`cp_fifo` 间断有效场景。
3. `pkt_olast` 收尾。
4. 不同 Legacy MCS 档位。
5. IFFT 输出与 openwifi IFFT 的逐点差异。

---
