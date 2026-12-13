---
status: done
verify: swift test --disable-sandbox --filter SettingsPersistenceContract
evidence: evidence/01-settings-contract.txt
---
# 设置键单一真源

## 输入输出

`SettingsKey` 成为 `AppSettingsSnapshot` 的 `CodingKeys`。持久化 JSON 的键集、结构体属性集、43 个键的编码 / 解码往返，由三条测试分别断言。

## 约束

- 磁盘上的旧 JSON（含 `null`、数组等罕见形状）必须仍能读。
- `triggerMode` 是 legacy 键：只解码，不写回。

## 验收

- 三条契约测试通过：属性集 == schema、编码键集 == schema、43 键非默认 JSON 往返。
- 全量单元测试通过，既有设置读取逻辑无损。

## 若被推翻

推翻即意味着存在第二份键清单——应先证明它为什么必须存在，再在测试里为两份清单加一致性断言；不能以"再加一处"的方式通过。
