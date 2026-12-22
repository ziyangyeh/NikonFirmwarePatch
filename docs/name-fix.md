# 名称显示补丁 / Device name fix

## 简体中文

这是本 fork 额外增加的自定义补丁，基于 NFP v0.5.2 的原厂 C 3.11 构建输出。它只修改固件里的名称选择分支，用于在相机配置字节 `0x4D5` 非 0 时仍显示正常名称（`Z_8_<序列号>`），不修改 NVRAM、地区、Wi‑Fi 组、配置或校准数据。

配置字节 `0x4D5` 有四个读取点，非 0 时选择 `HHHH`。本补丁把四个 `cbz w0, zero_path` 改成无条件 `b zero_path`：

| PC | 原指令 | 新指令 |
|---|---|---|
| `0x4035B5B8` | `0x34000140` | `0x1400000A` |
| `0x4072B8E0` | `0x34000140` | `0x1400000A` |
| `0x407369A8` | `0x340019C0` | `0x140000CE` |
| `0x40751188` | `0x340000C0` | `0x14000006` |

EG 模块 CRC、包体 CRC、SHA-1 和封装表会重新计算。输出包仍保持与输入相同的版本号、tag 和功能组合。

### 用法

先按上游 README 从原厂 `Z_8_0311.bin` 构建一个 NFP v0.5.2 输出，再应用本补丁：

```sh
python3 tools/apply_name_fix.py build/all/Z_8_0409.bin build/all-namefix/Z_8_0409.bin
```

输出文件路径必须不存在，且不能与输入相同。该步骤不是上游官方流程，`verify.py` 会因为额外的 4 条指令改动而拒绝这个输出。

### QEMU 验证

用原厂 C 3.11 和 NFP v0.5.2 `video-recording` 输出分别应用补丁；在 QEMU 以模拟配置 `0x4D5=1` 启动，启动阶段抓到：

- 未修补原厂：`HHHH / HHHH / HHHH`
- 应用本补丁后的 NFP 输出：`Z_8 / Z_8 / NCZ8`

与 `0x4D5=0` 时的正常结果一致。仅在 QEMU 验证，不代表真机刷机流程已由 QEMU 覆盖。

## English

This is a custom patch added by this fork for an NFP v0.5.2 build from stock C 3.11. It only changes the firmware's name-selection branches so the normal name (`Z_8_<serial>`) is used even when camera config byte `0x4D5` is nonzero. It does not modify NVRAM, region, Wi-Fi group, settings or calibration data.

The four `cbz w0, zero_path` branches that select `HHHH` when `0x4D5` is nonzero are changed to unconditional branches to the normal path (table above). EG/module/package CRCs, SHA-1 and the envelope are recomputed. The version, tag and feature selection are unchanged.

Build an NFP v0.5.2 output from the stock `Z_8_0311.bin` as described in the upstream README, then run:

```sh
python3 tools/apply_name_fix.py build/all/Z_8_0409.bin build/all-namefix/Z_8_0409.bin
```

The output path must not exist and must differ from the input. This is not part of the upstream verification flow; `verify.py` rejects the extra four instruction changes by design.

QEMU testing with config `0x4D5=1` produced `HHHH / HHHH / HHHH` for the unpatched firmware and `Z_8 / Z_8 / NCZ8` after applying this patch, matching the normal `0x4D5=0` result. This was verified only in QEMU, not through a camera update on real hardware.
