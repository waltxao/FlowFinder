---
name: macos-app-crash-hang-forensics
description: "macOS 原生 App 崩溃/卡死取证：从 DiagnosticReports（含 Retired）抢救 .ips，按“首行元数据 + 第二段 JSON”解析，核对镜像 UUID 后用 atos 把 imageOffset 还原到源码行，并用 sample 区分主线程卡死与后台线程阻塞。用于 SIGTRAP/EXC_BREAKPOINT/EXC_BAD_ACCESS、启动或无响应卡住、FFI/syscall 阻塞、测试宿主突然退出等场景；不适用于 iOS 模拟器、纯 Web 页面或没有进程/报告的纯代码审查。"
---

# macOS 崩溃 / 卡死取证

## 概述

先分流：进程已经死了，走 `.ips` 崩溃取证；进程还活着但界面无响应，走 `sample` 卡死取证。两条路的证据都必须绑定到同一个 PID、可执行文件路径和构建 UUID。

## 适用与不适用

适用：

- App 闪退、`SIGTRAP`/`EXC_BREAKPOINT`、`EXC_BAD_ACCESS`、`EXC_CRASH`。
- 转圈、无响应、启动卡住，需要判断是主线程还是后台队列。
- Xcode 测试宿主或自检进程没有汇总行就消失。
- 需要把崩溃栈落到具体 `file:line`。

不适用：

- iOS 模拟器、Web 页面。
- 只做代码审查，没有崩溃报告或运行进程。
- 需要长期性能剖析（用 Instruments，不用本 Skill 的 `sample` 快照）。

## 铁律

1. 先看进程是否存活：死亡 → `.ips`；存活但无响应 → `sample`。不要把两者混成一份结论。
2. 发现报告先复制到工作目录。`~/Library/Logs/DiagnosticReports/` 里的报告可能很快被移入 `Retired/`；原路径读不到时先去 `Retired/` 找，不要断言“没有报告”。
3. 符号化前必须核对崩溃镜像 UUID 与本地二进制/dSYM 的 UUID；不一致就换构建，不要解释 `atos` 的输出。
4. 主可执行文件的 `imageBaseAddress` 缺失或为 0 时，传给 `atos` 的地址是 `0x100000000 + imageOffset`；传裸 `imageOffset` 只会回显地址。`imageBaseAddress` 非 0 时以它为准。
5. `sample` 主线程空闲不等于 App 没卡。主线程停在事件循环、后台队列 100% 采样停在 `open(2)`/`read(2)`/锁等待，同样会造成空白、超时或转圈；要分别写“主线程卡死”和“后台线程阻塞”。
6. 涉及受保护目录不等于 TCC 拒绝。`open(2)` 长时间不返回是阻塞证据；EPERM 拒绝通常会快速返回。不要把“目录无响应”直接写成权限问题。
7. 结论必须带 PID、可执行文件路径、bundle id、版本、UUID、报告时间。不同副本或不同构建的证据不能拼在一起。

## 流程

### 0. 现场分流与证据保全

```bash
pgrep -fl "<AppName>"
ps -p <pid> -o pid=,command=
```

- 进程存活：记录 PID、路径、窗口状态，进入第 5 节。
- 进程已死：记录退出前的 PID、启动方式、最近一次操作，进入第 1 节。
- 先复制证据，再做分析：

```bash
EVIDENCE="$HOME/Desktop/crash-evidence-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$EVIDENCE"
cp -p "$REPORT" "$EVIDENCE/" 2>/dev/null || true
sample <pid> 5 1 -file "$EVIDENCE/sample.txt" 2>/dev/null || true
```

### 1. 抢救 .ips

报告常见位置：

```bash
ls -lt ~/Library/Logs/DiagnosticReports/*.ips 2>/dev/null | head
ls -lt ~/Library/Logs/DiagnosticReports/Retired/*.ips 2>/dev/null | head
```

- 按 App 名 + 时间找最近一份；把文件名和 mtime 记进报告。
- 如果原路径消失，去 `Retired/` 用同名文件继续；不要重新跑一遍就当作新问题。
- 系统级报告也可能在 `/Library/Logs/DiagnosticReports/`；拿到完整路径后直接传给脚本。
- 复制后再解析；不要对唯一一份报告做原地修改。

### 2. 分段解析 .ips

`.ips` 不是单个 JSON：

- 第 1 行：元数据 JSON（`app_name`、`app_version`、`bundleID`、`timestamp`、`bug_type`、`os_version`、`slice_uuid` 等）。
- 换行后的第 2 段：正文 JSON（`procName`、`pid`、`procPath`、`bundleInfo`、`exception`、`termination`、`faultingThread`、`threads`、`usedImages` 等）。

不要直接 `jq . report.ips` 或 `plutil` 整份文件。用脚本：

```bash
python3 scripts/ips_extract.py <report.ips>
python3 scripts/ips_extract.py <report.ips> --binary /path/to/App.app/Contents/MacOS/App
```

脚本会打印异常、故障线程、主镜像 UUID/基址，以及带正确 `base+offset` 的 `atos` 命令；传 `--binary` 时先校验 UUID，匹配才自动符号化。

手工检查时至少确认：

- `exception.type` / `exception.signal` / `termination.indicator`。
- `faultingThread` 指向的线程；如果缺失，找 `triggered: true` 的线程。
- `threads[faultingThread].frames[]` 的 `imageIndex` + `imageOffset`。
- `usedImages[imageIndex]` 的 `name`、`path`、`uuid`、`arch`、`imageBaseAddress`。

### 3. 判定崩溃类型

| 现象 | 常见含义 |
|---|---|
| `EXC_BREAKPOINT` + `SIGTRAP` | Swift runtime trap / 断言 / 强制解包 / 类型转换失败；优先看 App 帧和 `Collection`/`unsafeBitCast` 一类调用 |
| `EXC_BAD_ACCESS` | 野指针、释放后使用、越界；看 `vmSummary` 与故障地址 |
| `EXC_CRASH` + `SIGABRT` | 未捕获异常、`abort()`、框架终止 |
| `EXC_GUARD` | 受保护资源被非法操作（文件描述符、Mach port 等） |
| 无 `exception`、只有 `termination` | 被系统终止/看门狗/信号；先看 `termination` 与 `procExitAbsTime` |

### 4. 符号化

先找匹配构建：

```bash
dwarfdump --uuid /path/to/App.app/Contents/MacOS/App
# 或
dwarfdump --uuid /path/to/App.app.dSYM/Contents/Resources/DWARF/App
```

UUID 必须与 `usedImages` 中崩溃镜像的 UUID 完全一致（大小写不敏感）。不一致时不要继续解释旧符号。

计算地址：

```text
base = usedImages[i].imageBaseAddress
if base is missing or 0:
    base = 0x100000000          # macOS arm64 主可执行文件的默认 __TEXT vmaddr
address = base + frame.imageOffset
```

> `0x100000000` 是本次在 macOS arm64 主可执行文件上验证过的默认基址；非 arm64 或非主镜像先读 `imageBaseAddress` / `__TEXT` vmaddr，不要照搬。

```bash
atos -o /path/to/App.app/Contents/MacOS/App \
  -arch arm64 \
  -l 0x100000000 \
  0x100015DF4 0x1000C06A0 0x1000C097C
```

反例：`atos -l 0x100000000 0x15DF4 0xC06A0 0xC097C` 只会回显地址，因为少了 `0x100000000` 的加法。

如果 `.ips` 的帧里已经有 `symbol`，把 `atos` 结果当作“源码行验证”，不要因为报告里已有符号就跳过 UUID 校验。

### 5. 卡死取证：sample

```bash
sample <pid> 5 1 -file /tmp/app-sample.txt
python3 scripts/sample_triage.py /tmp/app-sample.txt
```

先核对报告头：`Process`、`Path`、`Load Address`、`Identifier`、`Version` 必须是你要分析的那个实例；同名副本/桌面版很容易混。

判定规则：

- 主线程叶子在 `mach_msg` / `__CFRunLoopServiceMachPort` / `nextEventMatchingMask`：主线程在事件循环里，不能仅凭“界面不动”判主线程卡死。
- 某个后台线程采样数等于总采样数，且叶子停在 `open`/`__open`/`read`/`recv`/`semaphore_wait`/`psynch` 等：这是后台阻塞。UI 可能表现为超时、空白或转圈，但主线程仍在处理事件。
- 主线程叶子不在事件循环，且停在 I/O、锁或长计算：才写“主线程卡死”。
- `sample` 只说明时间花在哪里，不直接证明根因；把 queue label、App 帧和源码行一起写进结论。

### 6. 报告模板

```text
结论：崩溃 / 卡死（一句话）
进程：<App> [pid] / <可执行文件路径> / <bundle id> / <版本>
报告：<ips 或 sample 路径> / <时间> / <UUID>
崩溃：<exception.type + signal> / 故障线程 <index> / <App 帧 file:line>
卡死：主线程 <事件循环/阻塞状态>；后台 <queue> <N/N 采样> 停在 <syscall>
判定依据：<UUID 匹配 / atos 输出 / sample 叶子>
未验证：<无法确认的部分>
```

## 坑位表

| 现象 | 处理 |
|---|---|
| 原路径的 `.ips` 突然不存在 | 去 `DiagnosticReports/Retired/` 找同名文件；先复制再解析 |
| `jq`/`plutil` 解析 `.ips` 失败 | 文件是两段 JSON；按首行分段，不要整份解析 |
| `atos` 原样回显地址 | 传了裸 `imageOffset`，或 `-arch`/`-l` 不对；改成 `base + imageOffset` |
| UUID 对不上 | 换了构建或拿错副本；重新 `dwarfdump --uuid`，不要继续解释 |
| 主线程 `mach_msg` 但界面卡住 | 看后台队列；找采样数 100% 的 I/O/锁叶子 |
| `open(2)` 长时间不返回 | 是阻塞，不是 EPERM/TCC 拒绝；结合路径、文件系统和调用方判断 |
| `sample` 路径是别的副本 | PID/路径不一致，重新按 PID 采样 |
| 报告里已有符号 | 仍要核对 UUID；用 `atos` 验证源码行 |

## 与其他 Skill 的分工

- 启动隔离副本、按 PID 定位、避免抢用户实例：`macos-isolated-app-ui-verification`。
- 窗口截图、坐标点击、像素测量：`macos-app-ui-verification`。
- 需要自动发现构建产物、比较多份 `.ips` 的 2/2 签名、深挖 `.ips` 字段：用 `macos-app-crash-ips-triage`；本 Skill 保留最小崩溃路径，重点补 `sample` 卡死分流。
- 本 Skill 只负责崩溃/卡死的事后证据、符号化和主线程/后台线程判定。

## 资源

- `scripts/ips_extract.py`：只读解析 `.ips`，回找 `Retired/`，输出异常/线程/镜像/UUID 与 `atos` 命令；`--binary` 校验并符号化。
- `scripts/sample_triage.py`：只读解析 `sample` 报告，输出主线程状态和 100% 采样线程的叶子调用。

## 验证记录

- 2026-10-23，FlowFinder（macOS arm64）：`.ips` 被移入 `Retired/` 后找回；UUID `F251230B-…7230` 对上 Debug 产物；`0x100000000 + 0xC06A0` 符号化到 `FileListView.swift:153`，裸 `0xC06A0` 只回显地址。
- 同轮 `sample`：主线程停在 `mach_msg`，`com.flowfinder.dirlist` 线程 1648/1648 停在 `open(2)`；据此把“磁盘无响应”从 TCC 猜测改判为后台 FFI 阻塞。
