# 64点 Radix-2 DIF SDF IFFT 硬件架构设计

自行设计 64点 16位宽 Radix-2 DIF **SDF (Single-path Delay Feedback)** IFFT，替代 OpenWifi 中基于 **SDC (Single-path Delay Commutator)** 架构的 `ifftmain` + `fftstage` + `hwbfly` 模块链。

## 已确认事项

- **架构**：SDF（而非 OpenWifi 的 SDC），只需一个延迟缓存，复杂度更低
- **蝶形运算**：不复用 OpenWifi `hwbfly`，自研精简实现。**但量化结果与 OpenWifi 等效**（详见第 3 节分析）
- **缩放策略**：convround 隐含每级除以 2，6 级累计 ÷64 = 1/N（详见第 3 节分析）
- **位反转排序**：ping-pong 缓冲实现流式输出
- **前导码 ROM**：若使用相同的 convround 参数，自研 IFFT 与 OpenWifi 的输出 0~1 LSB 差异，ROM 可沿用。但建议通过仿真验证后决定是否重新生成。

---

## 1. OpenWifi 原始架构分析：SDC 而非 SDF

### 1.1 SDC 架构特征（OpenWifi `fftstage` 的实际实现）

OpenWifi 的 `fftstage`（文件名为 `ifftstage.v`）采用的是 **SDC** 架构，核心特征：

```mermaid
graph LR
    subgraph "fftstage (SDC)"
        IN["输入 i_data"] --> imem["imem<br/>(输入缓存<br/>1<<LGSPAN)"]
        imem --> |"ib_a"| BFLY["hwbfly<br/>(外挂蝶形)"]
        IN --> |"ib_b"| BFLY
        BFLY --> |"ob_a (sum)"| MUX["输出交替器<br/>(oaddr控制)"]
        BFLY --> |"ob_b (diff×W)"| omem["omem<br/>(输出缓存<br/>1<<LGSPAN)"]
        omem --> MUX
        MUX --> OUT["输出 o_data"]
    end
```

**SDC 的 3 个关键特征**（均可在 `ifftstage.v` 中验证）：

| 特征 | 代码证据 |
|---|---|
| ① **双存储器**：`imem` + `omem` | 第 123 行 `imem[0:((1<<LGSPAN)-1)]`，第 126 行 `omem[0:((1<<LGSPAN)-1)]` |
| ② **蝶形外挂**：`hwbfly` 作为独立模块同时接收双输入、产出双输出 | 第 212-218 行 `hwbfly bfly(..., ib_a, ib_b, ..., ob_a, ob_b, ...)` |
| ③ **输出交替器**：通过 `oaddr[LGSPAN]` 在 `ob_a` 和 `omem` 间切换 | 第 284 行 `o_data <= (!oaddr[LGSPAN]) ? ob_a : pre_ovalue` |

**资源开销**：每级需要 **2×(1<<LGSPAN)** 个存储单元（imem + omem 各一份）。

### 1.2 SDC vs SDF 对比

| 维度 | SDC（OpenWifi） | SDF（自研目标） |
|---|---|---|
| 延迟存储器 | 2 个（imem + omem） | **1 个**（反馈共用） |
| 蝶形单元 | 外挂独立模块，双输入双输出 | **内嵌**于级内，通过反馈 MUX 控制 |
| 存储量/级 | 2 × (1<<LGSPAN) | **1 × (1<<LGSPAN)** |
| 总存储量 | 2 × (32+16+8+4) = **120** words | **60** words |
| 控制复杂度 | 需要 iaddr + oaddr 双地址器 | 仅需 **1 个计数器** |
| 流水线延迟 | 蝶形单元的流水线延迟需要额外对齐 | 蝶形运算与反馈直接耦合，无需对齐 |

> [!TIP]
> SDF 架构的存储量是 SDC 的 **一半**，且控制逻辑更简单，非常适合 Zynq 7010 的资源约束。

---

## 2. SDF 架构设计

### 2.1 SDF 级内数据流

```mermaid
graph LR
    IN["输入<br/>x(n)"] --> MUX_IN{反馈MUX}
    MUX_IN --> |前半区:直通| DELAY["移位寄存器<br/>(1<<LGSPAN)"]
    DELAY --> |延迟输出| BF_A["蝶形 A 端"]
    IN --> |后半区| BF_B["蝶形 B 端"]
    BF_A --> SUM["A+B"]
    BF_B --> SUM
    BF_A --> DIFF["A-B"]
    BF_B --> DIFF
    SUM --> OUT["级输出"]
    DIFF --> CMUL["×W(k)<br/>旋转因子"]
    CMUL --> |反馈写回| MUX_IN
```

**SDF 级的工作流程**（以 LGSPAN=5，延迟=32 为例，一帧 64 点）：

| 时段 | 输入点 | 延迟线操作 | 蝶形操作 | 级输出 |
|---|---|---|---|---|
| n=0~31（前半区） | x[0]~x[31] | 输入直写入延迟线 | **不运算** | 输出延迟线旧值（首帧无效） |
| n=32~63（后半区） | x[32]~x[63] | 读出 x[n-32]（= 蝶形 A 端） | sum=A+B, diff=(A-B)×W | **sum 直出**，diff×W **写回延迟线** |
| n=64~95（下一帧前半区） | x'[0]~x'[31] | 输入直写入，覆盖 diff×W | 不运算 | **输出上一帧的 diff×W** |

**关键**：延迟线在后半区写入 `diff×W`，在下一帧前半区读出——这就是 **Feedback（反馈）** 的含义。

### 2.2 顶层数据流

```mermaid
graph LR
    IN["i_sample<br/>32bit IQ"] --> S64["sdf_stage<br/>LGSPAN=5<br/>延迟=32"]
    S64 --> S32["sdf_stage<br/>LGSPAN=4<br/>延迟=16"]
    S32 --> S16["sdf_stage<br/>LGSPAN=3<br/>延迟=8"]
    S16 --> S8["sdf_stage<br/>LGSPAN=2<br/>延迟=4"]
    S8 --> S4["sdf_stage_4<br/>(乘±j特化)<br/>延迟=2"]
    S4 --> S2["sdf_stage_2<br/>(纯加减)<br/>延迟=1"]
    S2 --> BR["bitreverse"]
    BR --> OUT["o_result<br/>32bit IQ"]
```

### 2.3 顶层接口

```verilog
module ifft64_sdf (
    input  wire        i_clk,
    input  wire        i_reset,
    input  wire        i_ce,
    input  wire [31:0] i_data,      // {I[15:0], Q[15:0]}
    output wire [31:0] o_data,
    output wire        o_sync
);
```

### 2.4 特化级 (消除延迟倒挂)

#### `ifft_stage_4` — 4 点特化（乘 +j，无 DSP）

SDF 结构，延迟存储等于 2，为了确保流水延迟 $P < span(2)$ 避免数据冲突，需要抛弃 DSP 并把流水线压至 **P=1**。

- 旋转因子只有 $W_4^0=1$ 和 $W_4^1=+j$（IFFT 的正相旋转）。
- $W=+j$ 等效为直接线序互换：`{I_new, Q_new} = {-Q_old, I_old}`。
- n=0,1：写入延迟线
- n=2（首拍）：`diff` 缩放直通写入 (乘以 1)。
- n=3（尾拍）：`diff` 交叉互换求逆产生 $+j$ 后写回。
- 无需哪怕半个 DSP 乘法器，极大减少资源占用并加速了频率。

#### `ifft_stage_2` — 2 点特化（纯加减）

SDF 结构，延迟存储仅等于 1，为了适配，采用 **P=1** 时序加写前馈：

- 全程旋转因子仅为 1，没有任何复数交叉，仅剩 `sum / diff`。
- 因 $P(1) == span(1)$，会在 n=1 时发生同地址 `0` 的当面读写撞车。
- **必须**引入写穿透逻辑（Write-First Bypass：`(we && r==w) ? write_data : ram_out`），拦截将写未存的值直接给前级运算。

---

### 2.5 位反转排序模块

- 使用 128 深度 RAM 作为 ping-pong 缓冲，写地址为 7 bit
- 高 1 bit 用于页切换，低 6 bit 对应 64 点帧内地址
- 输入数据按自然到达顺序连续写入当前页
- 输出数据从另一页按位反转地址连续读出
- 第一帧先完成装填，之后进入稳定流式输出

对 64 点 IFFT，读地址可写为：

`rdaddr = {~wraddr[6], wraddr[0], wraddr[1], wraddr[2], wraddr[3], wraddr[4], wraddr[5]}`

其中：

- `wraddr[5:0]` 是顺序写入的帧内地址 `0..63`
- 读出时将这 6 bit 做 bit reverse
- `wraddr[6]` 作为 bank 位取反，保证“写当前页、读上一页”

## 3. 蝶形量化分析：自研 SDF 与 OpenWifi SDC 等效性

### 3.1 核心发现：`BFLYSHIFT=0` 隐含每级 ÷2

> [!IMPORTANT]
> **之前方案中"SHIFT=0 意味着不缩放"是错误的。**

系数归一化：ROM 中 $W^0 = 1.0$ 编码为 `0x40000` = $2^{18}$ = $2^{CWIDTH-2}$

追踪 `hwbfly` 的两条路径（IWIDTH=16, CWIDTH=20, SHIFT=0）：

| 路径 | 运算 | convround 参数 | 截取位 | 等效缩放 |
|---|---|---|---|---|
| 直通 (A+B) | sum(17-bit) → 零填充 ×2^18 → 37-bit | #(37, 16, 2) | [34:19] | **sum / 2** |
| 乘法 ((A-B)×W) | diff × coef_int = diff × twiddle × 2^18 → 38-bit | #(39, 16, 4) | [34:19] | **diff × twiddle / 2** |

**两条路径都丢弃底部 19 位，且都隐含除以 2。** 6 级累计 = ÷64 = IFFT 的 1/N。

### 3.2 自研蝶形的等效 convround 参数

自研蝶形使用标准 4 次乘法（而非 Karatsuba 3 次），中间位宽略有不同，但 convround 参数选择使得最终截取的位段相同：

| 路径 | 自研参数 | OpenWifi 参数 | 截取位段 | 差异 |
|---|---|---|---|---|
| 直通 | convround #(37, 16, 2) | convround #(37, 16, 2) | [34:19] | **完全一致** |
| 乘法 | convround #(**38**, 16, **3**) | convround #(**39**, 16, **4**) | [34:19] | **等效** |

### 3.3 Karatsuba vs 标准复乘的精度差异

| 维度 | OpenWifi Karatsuba | 自研标准复乘 |
|---|---|---|
| 乘法次数 | 3 次（ac, bd, (a+b)(c+d)） | 4 次（ac, bd, ad, bc） |
| DSP48/级 | **3 个** | **4 个** |
| P1/P2 中间宽 | 36-bit（37-bit 截为 36）| 37-bit（完全保留） |
| 最终精度差异 | 0 LSB（正常数据），±1 LSB（极端数据） | 基准 |

Karatsuba 的 36-bit 截断不丢信息（因 $|P| \leq 2^{35}$，第 37 位是冗余符号位），所以实际输出**完全一致**。

### 3.4 结论

> [!TIP]
> 只要使用相同的 CWIDTH=20 系数 ROM、复用 `convround` 模块、且直通路径做 CWIDTH-2=18 位零填充对齐，自研 SDF 的 IFFT 输出与 OpenWifi SDC 的 IFFT 输出差异为 **0~1 LSB**。
>
> 因此**前导码 ROM 理论上可以沿用**（但建议仿真验证后确认）。

### 3.5 必须避免的设计陷阱

1. **组合位宽解包与零扩展**：不要直接拼接 `delay_out[15:0]` 隐式给加法器，这会引发符号位丢失。必须用 `$signed()` 强制符号扩展，或者像 OpenWifi 那样手动加上 `{2{sum[IWIDTH]}}` 处理。
2. **直通路径零填充**：左分支输出必须填充符号位和 CWIDTH-2=18 个零后再做 convround（例如：`{{2{sum_i[16]}}, sum_i, 18'b0}` 生成严格的 37 位向量），否则绝对会与乘法路径的截断段发生错位偏移。
3. **convround SHIFT 参数**：自研乘法路径 `mpy_i/q` 为 38-bit，因此必须设定 `SHIFT=3`。直通路径为 37-bit，必须设 `SHIFT=2`，二者提取的都是真正的 `[34:19]` 段位，舍弃 19 位底部精度。
4. **系数位宽变更**：若改 CWIDTH，所有 convround 参数必须同步修改

---

## 4. SDF 的流水线数据冲突 (Data Hazard) 与存储介质特化

由于组合逻辑在 100MHz+ 下会严重违例，蝶形单元必须打流水线（例如 $P=3$ 拍）。而在 SDF 架构下，流水线会随着不同缓存深度的变化引发不同维度的 **Data Hazard（数据重叠冲突）**。

### 4.1 深度充足时的冲突与“地址错位”解法

SDF 要求缓存物理深度等于 $span = N/2$。如果流水线深度为 $P$，则写入滞后 $P$ 拍完成。如果 $span > P$，数据最终能顺利写进缓冲，但在存取瞬间容易发生地址重叠与覆盖。

- **等效缩减法**：针对前四级 (`stage_64/32/16/8`)。物理依然声明全量数组，但令写指针 `addr_w` 永远比读指针 `addr_r` 滞后 $P=3$ 拍 (`w = r - 3`)。物理上构筑了一个有效深度为 $span - 3$ 的安全循环缓冲。

### 4.2 深度不足时的延迟倒挂 ($span \le P$)

当到达末尾两级：`stage_4` ($span=2$) 与 `stage_2` ($span=1$) 时，若生搬硬套前文的 $P=3$ 架构会引发致命的**延迟倒挂**。
当我们需要与半周期前的数据 $X_0$ 对冲时，由于 $P \ge span$，$X_0$ 居然还**卡在流水线的前级移位缓存中，根本没落进 RAM！** 此时发生极其恶劣的数据断层断档，读出的皆为随机乱码，必须要按照 2.5 节将架构爆改为 $P=1$ 特化级。

### 4.3 LUTRAM 带来的“组合读取”异步红利 (P=3 真流水线激活)

由于本方案锁定为 64点 IFFT，其最大的一级缓存深度仅为 32 words (128 Bytes)。这种微粒度的存储器定然会被 Vivado **强制综合为基于 SLICEM 的 分布式 RAM (LUTRAM)**，而不是硬核块级 RAM (BRAM)。

- **BRAM 缺点**：强制要求同步读取（硬生生吃掉 1 拍时钟）。
- **LUTRAM 大优**：物理原生支持完全异步的**组合逻辑直接相连读取**（0 拍延时）。

我们借此物理特性，将代码改为 `wire delay_out = delay_line[addr]` 在 1 拍内直接结合 `i_data` 对冲完加减运算！我们由此“偷”出了整整 1 个时钟周期！
接着，我们把偷出来的这 1 拍毫不留情地分配给了 DSP48 的 **内部 MREG 流水线触发器** 去寄存乘积结果。

在这番重组后：**总流水延迟 P 依然是 3 拍不变，寻址数学模型也完美兼容不变，但整个蝶形物理上变成了无比纯正、完全打通 DSP 流水级的超短关键路径**。这个特化将让系统轻易横跨 200MHz 及更高的频率大关！

---

## 5. 位宽流动与对齐图

| 处理环节 | 位宽 | 截取与对齐逻辑 (含符号) |
|---|---|---|
| 级间数据 (I/Q) | 16 bit | 固定格式 |
| 蝶形加减 (sum/diff) | 17 bit | 带符号运算，$signed(A) \pm $signed(B) |
| 左支路扩展 (sum) | 37 bit | {2位符号扩展, 17位自身, 18位补零} |
| 复乘中间积 (prod) | 37 bit | 17 bit diff $\times$ 20 bit coef |
| 复乘重组 (mpy) | 38 bit | 37 bit prod $\pm$ 37 bit prod |
| 左支路截断 (convround)| 16 bit | 37位入，`SHIFT=2`，取 `[34:19]` |
| 右支路截断 (convround)| 16 bit | 38位入，`SHIFT=3`，取 `[34:19]` |

---

## 6. 前导码 ROM 处理

鉴于第 3 节的分析结论（自研 SDF 与 OpenWifi SDC 输出 0~1 LSB 差异），有两种方案：

- **方案 A（推荐）**：先沿用 OpenWifi 原有 ROM，完成 IFFT 仿真后与 OpenWifi IFFT 的输出对比。若差异确实≤1 LSB，则无需修改。
- **方案 B**：用自研 IFFT 仿真 L-STF/L-LTF 频域序列，重新生成 ROM 值，确保绝对一致。

---

## 7. 验证计划

1. **子模块单元测试**：对 `ifft_stage` 灌入已知序列，检查蝶形输出
2. **顶层闭环**：灌入单子载波频域数据，验证输出为纯正弦
3. **Python 对比**：用 `numpy.fft.ifft` 生成参考，与 Verilog 仿真比较，量化 SQNR
4. **与 OpenWifi 输出对比**：同一输入灌入两个 IFFT，逐点对比差异
5. **集成测试**：替换 `tx_fsm2_mod_ifft` 中的实例，运行完整帧级仿真
