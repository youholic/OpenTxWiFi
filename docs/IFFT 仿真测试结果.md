# ifft_sdf_64 仿真测试结果

## 文档说明

本文档用于记录 `ifft_sdf_64` 各测试用例的实际执行结果。

---

## TC-IFFT-001

- 测试名称：复位与空闲
- Testbench：ifft_sdf_64_tb.v
- 执行方式：`source ifft_sdf_64_tb.tcl` `TESTCASE=1`
- 输入向量：无有效输入，`i_reset=1` 后释放，`i_ce=0`
- 结果：`PASS`
- 关键日志：`PASS: TC-IFFT-001 reset and idle behavior is correct`
- 波形：ifft_sdf_64_tb.vcd
- 备注：首次运行因 testbench 在时钟沿同拍采样，出现误报；修正采样时序后通过

---

## TC-IFFT-002

- 测试名称：全零输入
- Testbench：ifft_sdf_64_tb.v
- 执行方式：`source ifft_sdf_64_tb.tcl` `TESTCASE=2`
- 输入向量：无有效输入，`i_reset=1` 后释放，`i_ce=0`
- 结果：`PASS`
- 关键日志：`PASS: TC-IFFT-002 all zero input`
- 波形：ifft_sdf_64_tb.vcd
- 备注：首次报错原因 testbench 在等首个 o_sync 的无效窗口里就开始检查 o_data 了

---

## TC-IFFT-003

- 测试名称：单频点输入
- Testbench：`ifft_sdf_64_tb.v`
- 执行方式：`source ifft_sdf_64_tb.tcl` `TESTCASE=3`
- 输入向量：`load_dc_tone_vector()` `32'h1000_0000`
- 结果：`PASS` `32'h0040_0000`
- 关键现象：输出恢复为单一直流，不再出现两个直流平台交替
- 关键日志：`PASS: testcase=3 name=TC-IFFT-003 single tone input`
- 修复说明：
  `ifft_stage_2.v` 原实现存在末级 2 点蝶形时序/位宽问题，修正后 testcase 通过
- 波形：ifft_sdf_64_tb.vcd 已检查
- 备注：本次通过依赖对 `ifft_stage_2.v` 的手动修正

---

## TC-IFFT-004

- 测试名称：共轭对称输入
- Testbench：`ifft_sdf_64_tb.v`
- 执行方式：`source ifft_sdf_64_tb.tcl` `TESTCASE=0`
- 输入向量：`load_conj_sym_vector()`
- 结果：`PASS`
- 关键日志：`PASS: testcase=4 name=TC-IFFT-004 conjugate symmetric input`
- 波形：ifft_sdf_64_tb.vcd 已检查
- 备注：无

---

## TC-IFFT-005

- 测试名称：固定混合向量
- Testbench：`ifft_sdf_64_tb.v`
- 执行方式：`source ifft_sdf_64_tb.tcl` `TESTCASE=0`
- 输入向量：`load_mix_fixed_vector_a()`
- 结果：`PASS`
- 关键日志：`PASS: testcase=5 name=TC-IFFT-005 fixed mixed vector`
- 波形：ifft_sdf_64_tb.vcd 已检查
- 备注：无

---

## TC-IFFT-006

- 测试名称：`i_ce` 暂停恢复
- Testbench：`ifft_sdf_64_tb.v`
- 执行方式：`source ifft_sdf_64_tb.tcl` `TESTCASE=0`
- 输入向量：`load_mix_fixed_vector_a()`
- 结果：`PASS`
- 关键日志：`PASS: testcase=6 name=TC-IFFT-006 i_ce pause resume`
- 波形：ifft_sdf_64_tb.vcd 已检查
- 备注：无

---

## TC-IFFT-007

- 测试名称：连续两个 frame 输入
- Testbench：`ifft_sdf_64_tb.v`
- 执行方式：`source ifft_sdf_64_tb.tcl` `TESTCASE=0`
- 输入向量：`load_mix_fixed_vector_a()` `load_mix_fixed_vector_b_to_alt()`
- 结果：`PASS`
- 关键日志：`PASS: testcase=7 name=TC-IFFT-007 continuous two frame streaming`
- 波形：ifft_sdf_64_tb.vcd 已检查
- 备注：无

---

## TC-IFFT-008

- 测试名称：OpenWifi 对拍
- Testbench：`ifft_sdf_64_tb.v`
- 执行方式：`source ifft_sdf_64_tb.tcl` `TESTCASE=8`
- 输入向量：`load_mix_fixed_vector_a()` `load_mix_fixed_vector_b()`
- 结果：`PASS`
- 关键日志：`PASS: testcase=8 name=TC-IFFT-008 openwifi compare`
- 修复说明：
  `ifft_stage_2.v` 末级 `convround` 的 `SHIFT` 初始未设为 `1`，导致输出幅度相对 OpenWifi 参考实现放大 2 倍；修正为 `SHIFT=1` 后，对拍通过
- 对拍结论：与 OpenWifi `ifftmain.v` 无结构性偏差，逐点比较通过
- 波形：`ifft_sdf_64_tb.vcd` 已检查
- 备注：该用例验证了当前 `ifft_sdf_64` 与 OpenWifi 参考实现在固定向量下的一致性

---

## 汇总

| 用例编号 | 结果 | 备注 |
|---|---|---|
| `TC-IFFT-001` | `PASS` | 复位与空闲行为正确 |
| `TC-IFFT-002` | `PASS` | 全零输入 |
| `TC-IFFT-003` | `PASS` | 单频点输入，修正 `ifft_stage_2.v` 后通过 |
| `TC-IFFT-004` | `PASS` | 共轭对称输入 |
| `TC-IFFT-005` | `PASS` | 固定混合向量 |
| `TC-IFFT-006` | `PASS` | `i_ce` 暂停恢复 |
| `TC-IFFT-007` | `PASS` | 连续两个 frame 输入 |
| `TC-IFFT-008` | `PASS` | 修正 `ifft_stage_2.v` 末级 `convround SHIFT=1` 后与 OpenWifi 对拍通过 |
