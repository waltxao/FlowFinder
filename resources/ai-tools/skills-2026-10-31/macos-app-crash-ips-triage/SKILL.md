---
name: macos-app-crash-ips-triage
description: "macOS 原生 App 崩溃 .ips 取证与符号化：从 ~/Library/Logs/DiagnosticReports 及 Retired/ 取报告，按 faultingThread 与 usedImages UUID 对齐构建产物，用 atos -l <__TEXT vmaddr> <vmaddr+imageOffset> 解析到源码行，并用两个独立进程的相同签名确认 2/2 复现。用于 EXC_BREAKPOINT/SIGTRAP、EXC_BAD_ACCESS、libswiftCore 栈顶、AX 驱动崩溃、报告被移入 Retired、atos 返回原地址、UUID 不匹配等场景；不适用于 iOS 模拟器、Web 页面、只做 UI 截图或进程仍存活的无响应/卡死（后者用 macos-app-crash-hang-forensics）。"
---

# macOS App .ips 崩溃取证

把“崩了”变成可复核的源码行：报告 → 故障线程 → UUID 对齐 → 偏移符号化 → 独立复现。

## 何时使用

- macOS 原生 App 崩溃，手上有 `.ips` 或需要自己找最新报告。
- 栈顶是 `libswiftCore`、`libsystem_kernel` 等系统库，只有偏移没有 App 函数名。
- 需要判断 `EXC_BREAKPOINT/SIGTRAP`、`EXC_BAD_ACCESS` 是否确定性复现。
- AX / VoiceOver / 自动化驱动触发崩溃，需要把偏移落到源码行。
- 报告从 `DiagnosticReports/` 消失，或 `atos` 只返回原地址。

不适用：iOS 模拟器、Web 页面、只做 UI 截图或像素测量；那些用 `macos-app-ui-verification`。进程仍存活、界面无响应、需要 `sample` 判断主线程/后台线程：用 `macos-app-crash-hang-forensics`；本 Skill 只处理进程已死亡的 `.ips`。AX 崩溃的隔离副本复现用 `macos-isolated-app-ui-verification`，本 Skill 只消费报告。

## 铁律

1. **只读取证**：不修改、不移动 `.ips`；不上传报告或二进制到第三方符号化服务。
2. **两处都找**：`~/Library/Logs/DiagnosticReports/` 和 `Retired/`；系统级 `/Library/Logs/DiagnosticReports/` 也查。
3. **只信 faultingThread**：不要默认 `threads[0]`。
4. **先对齐 UUID**：报告 `usedImages[].uuid` 必须与 `dwarfdump --uuid` 的构建产物一致；不一致就换产物，不硬解。
5. **地址用偏移**：`imageOffset` 是相对偏移；传 `<__TEXT vmaddr> + imageOffset` 给 `atos`，不要只传 offset。
6. **不用运行时 base**：报告里的 `base` 可能是 0，也可能是 ASLR 后的地址，都不能直接作为 `-l`。
7. **2/2 才算复现**：两个独立进程、同一构建 UUID、相同异常码与故障线程 App 帧；同一 PID 的重复报告不算。
8. **解析不出就写 UNRESOLVED**：不要猜函数名，不要把系统库栈顶当根因。

## 流程

### 1. 找报告

```bash
ls -lt ~/Library/Logs/DiagnosticReports/*.ips ~/Library/Logs/DiagnosticReports/Retired/*.ips 2>/dev/null | head
```

文件名通常为 `<App>-YYYY-MM-DD-HHMMSS.ips`。`ls` 看到后报告仍可能被系统移入 `Retired/`；后续命令以实际路径为准。

### 2. 一条命令解析并符号化

```bash
SKILL=~/.qoder-cn/skills/macos-app-crash-ips-triage
python3 "$SKILL/scripts/triage_ips.py" --app <AppName>
```

默认取该 App 最新报告，自动在 DerivedData / Caches 中找 UUID 匹配的构建产物，解析故障线程里的 App 帧。输出包括：

- 报告路径、captureTime、PID、进程路径、bundle ID
- `exception.type / signal / codes`、termination
- `faultingThread` 及其队列名
- App 镜像 UUID（以及不可直接使用的运行时 base）
- 匹配的二进制路径、`__TEXT` vmaddr
- App 帧：`+imageOffset → symbol → source:line`
- 单份报告的签名；多份报告时给 MATCH/DIFF

指定报告或产物：

```bash
python3 "$SKILL/scripts/triage_ips.py" --ips <a.ips> --binary <binary-or-dSYM>
```

### 3. 手工核对（脚本找不到产物时）

1. 解析 `.ips` 的两段 JSON：

```bash
python3 - "$IPS" <<'PY'
import json, sys
p = sys.argv[1]
lines = open(p, encoding="utf-8").read().splitlines()
header = json.loads(lines[0])
body = json.loads("\n".join(lines[1:]))
print("bundle:", header.get("bundleID"))
print("exception:", body.get("exception"))
print("faultingThread:", body.get("faultingThread"))
ft = body["faultingThread"]
for i, f in enumerate(body["threads"][ft]["frames"][:10]):
    img = body["usedImages"][f["imageIndex"]]
    print(i, img.get("name"), hex(f.get("imageOffset", 0)), f.get("symbol"))
PY
```

2. 对齐 UUID：

```bash
xcrun dwarfdump --uuid <binary-or-dSYM>
```

3. 解析 App 帧：

```bash
xcrun atos -o <binary-or-dSYM> -arch arm64 -l 0x100000000 0x100000000+<imageOffset>
```

`0x100000000` 是 Xcode arm64 主可执行文件的常用 `__TEXT` vmaddr；用下面命令确认，不要用报告里的运行时 base：

```bash
xcrun otool -arch arm64 -l <binary> | grep -A4 'segname __TEXT'
```

4. 如果 `atos` 返回原地址：先检查是否只传了 offset，再检查 UUID/arch，再检查 `-l` 是否为 `__TEXT` vmaddr。

### 4. 做 2/2 复现

1. 关闭旧实例，重新启动一个独立进程（隔离副本优先）；重复同一操作。
2. 对新报告再跑脚本。
3. 两份一起比较：

```bash
python3 "$SKILL/scripts/triage_ips.py" --ips <crash1> --ips <crash2>
```

脚本的签名取故障线程前 3 个 App 帧（通常就是崩溃现场）；完整 App 帧仍会打印，人工判断时可对照。签名还包含异常类型、信号、codes 和 App UUID。

只有输出 `REPRO SIGNATURE: MATCH (2/2)`，且两个 PID 不同，才写“2/2 复现”。如果签名不同，分别列出差异，不要合并成一个结论。

### 5. 写报告

```text
崩溃：<exception.type> / <signal>（codes: <codes>）
位置：<App> +0x<imageOffset> → <symbol> → <file>:<line>
构建：UUID <uuid>（与 <binary/dSYM> 一致）
复现：2/2（PID <a> @<time>；PID <b> @<time>，签名一致）
未决：<解析不出/无 App 帧/需要 dSYM/需要第二次复现>
```

`libswiftCore` 的 `_assertionFailure`、`_ArrayBuffer._getElementSlowPath`、`Collection.map` 只是 Swift runtime trap 的表面栈；继续往下找 App 帧。

## 关键字段

| 位置 | 字段 | 用途 |
|---|---|---|
| header | `app_name`、`bundleID`、`timestamp` | 报告归属与时间 |
| body | `exception.type/signal/codes` | 崩溃类型与异常码 |
| body | `termination` | 终止方式（如 SIGNAL / Trace/BPT trap） |
| body | `faultingThread` | 真正崩溃的线程索引 |
| `threads[i]` | `frames[].imageIndex/imageOffset/symbol` | 帧所属镜像与相对偏移 |
| `usedImages[]` | `uuid`、`arch`、`path`、`base` | 对齐产物；`base` 仅供记录，不用于 atos |

## 常见坑

| 现象 | 原因 | 处理 |
|---|---|---|
| `FileNotFoundError` / 报告消失 | 系统把报告移入 `Retired/` | 两个目录都搜 |
| `atos` 返回原地址 | 只传了 offset，或 `-l`/UUID/arch 不对 | 传 `vmaddr+offset`，先对齐 UUID |
| `base` 为 0 或很大 | 字段不可用 / ASLR 运行时基址 | 用 `otool -l` 的 `__TEXT` vmaddr |
| UUID 不匹配 | 构建已重建、Debug/Release 混用 | 找同 UUID 的产物或 dSYM，不硬解 |
| 栈顶全是 `libswiftCore` | Swift runtime trap | 继续看下面的 App 帧 |
| 只有 `<compiler-generated>` | 内联/无行号 | 看相邻 App 帧，或用 `atos -i` |
| `atos --fullPath` 中文路径乱码 | atos 按 Mac Roman 解码 UTF-8 路径 | 脚本已做回环修复；手工时看 `basename:line`，或不加 `--fullPath` |
| 两份报告签名不同 | 不是同一崩溃 | 分别记录，不写 2/2 |
| 只有一份报告 | 未做独立复现 | 写“1 次，未达 2/2” |

## Resources

- `scripts/triage_ips.py`：只读解析 `.ips`、UUID 对齐、`atos` 符号化、多报告签名比较。用 `--help` 查看参数。
