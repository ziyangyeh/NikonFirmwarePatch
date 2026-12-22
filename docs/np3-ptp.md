# PTP 直写 NP3 / Write an NP3 over PTP

本 fork 的自定义补丁（Z8 C 3.11）。原厂 PTP 只能写传统优化校准；本补丁让主机把完整的 Flexible Color NP3 文件直接写进 C1–C9，不需要存储卡和机内菜单。**只在 QEMU 中验证过，没有在真机上刷过。**

A fork-only patch for Z8 C 3.11. Stock PTP writes only classic Picture Controls; this lets a host write a complete Flexible Color NP3 file into C1–C9. **Verified in QEMU only.**

## 协议 / Protocol

扩展 `SetPicCtrlData`（`0x90CD`），数据方向为主机到相机。

| 字段 | 值 |
|---|---|
| param1 | 槽位 `201`–`209`（C1–C9） |
| param2 | `2`：数据阶段是一个完整的 NP3 文件 |
| param3 | `0` 照片组，`1` 视频组 |
| param4 | NP3 文件字节数（`12`–`4096`） |
| data | NP3 文件原样字节（含末尾的 4 个零字节） |

| 响应 | 含义 |
|---|---|
| `0x2001` | 已写入 |
| `0x201D` | 槽位、组或参数个数不对 |
| `0x200F` | 数据不是可接受的 NP3：文件头、记录长度、`param4` 不符，机内解析器拒绝，或基底不是 Flexible Color；也可能是相机当前状态不允许（与原厂写入相同的检查） |
| `0x2019` | 相机忙（原厂检查） |
| `0x2002` | 保存失败 |

能力探测：原厂固件对 4 个非零参数返回 `0x2006`。`param2` 为 `0`/`1` 的原厂写入行为不变。

Capability probe: stock firmware answers `0x2006` to four non-zero parameters. Stock writes with `param2` 0 or 1 are unchanged.

```python
code, _, _ = ptp.transaction(0x90CD, (201, 2, 0, len(np3)), data=np3)
```

## 构建 / Build

```sh
python tools/apply_np3_ptp.py INPUT.bin OUTPUT.bin [--eg-output MAIN.bi]
```

`INPUT.bin` 是原厂 `Z_8_0311.bin`、NFP 构建输出或应用过名称补丁的输出。版本号不变。需要 clang。`verify.py` 会拒绝加了本补丁的输出，这是预期的。

The input is the stock package, an NFP build, or a name-fixed build. The version number is kept. `verify.py` rejects the result by design.

## 实现 / Implementation

代码在 `patches/z8np3/src/hooks.S`，放在 `0x40BB0000`，并把启动时的代码复制上界扩到 `0x40BB1000`。

| 位置 | 改动 |
|---|---|
| `0x407F1DC8` | 参数个数检查：仅 `param2=2` 时放宽到 4 |
| `0x407F1E10` | `param2=2` 在原厂槽位与相机状态检查中按 `0` 处理（只允许 C 槽） |
| `0x407F1EE4`、`0x407F1F0C` | 校验 NP3 的记录结构 |
| `0x410ADCA8` | NP3 解析器读文件处：数据已在内存时直接使用 |
| `0x407F25D8` | 执行：解析并保存 |
| `0x41184D8C` | 代码复制上界 |

解析用相机自己的 NP3 解析器（`0x410ADC64`）。保存用「管理优化校准 → 载入/保存 → 复制到照相机」的同三个调用：色调曲线（NP3 记录 `0x0002`，`0x242` 字节，经 `0x410D81F0`）、基本记录（`0x410D80F8`）、Flexible Color 参数块（`0x2C` 字节，经 `0x410DB318`）。没有曲线记录的文件会写入全零曲线，与菜单行为一致。

## 限制 / Limits

- QEMU 里设置只在内存中，关机即丢，所以**掉电保持没有验证**。保存走的是菜单导入的同一组函数。
- 没有验证实拍成像，也没有验证写入当前正在使用的槽位时的实时刷新。
- 视频组只验证了写入与回读名称。
- 测试用的 NP3 都是 978 字节、版本 `0310` 的同一来源文件。
- 非 Flexible Color 的 NP3 一律拒绝。
- 刷改过的固件有风险，需要所有者决定。

Settings live only in RAM under QEMU, so persistence across power-off is untested, as are image rendering and live refresh of the slot in use. Non-Flexible-Color NP3 files are refused.
