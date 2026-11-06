# 会话取证

`read_chat_session` 是快照，不是全文。目标轮次不在窗口里时，不要反复调大 `turnLimit`，直接读本地 jsonl。

## read_chat_session 的边界

| 参数 | 作用 | 限制 |
|---|---|---|
| `sessionId` | 会话 ID | 必填；不是 `chatSessionId` |
| `voiceSessionId` | 只看某个语音会话 | 可选 |
| `turnLimit` | 最近用户轮数 | 1–20，默认 5；带 `voiceSessionId` 时默认 20 |
| `includeToolOutputs` | 带工具输出 | 默认 false |
| `maxOutputCharsPerItem` | 每条预算 | 200–8000，默认 2000 |

没有 `offset`、`before`、`after` 之类的翻页参数。返回里的 `hasMoreBefore: true` 只表示还有更早内容，不能靠再次调用取到。

## 找到 jsonl

```bash
find ~/.qoder-cn/projects -name "<sessionId>*.jsonl"
```

目录名是工作区路径的转义形式，含中文时不可猜，必须用 `find`。例如 `/Volumes/Iris-Data/文件管理系统` 对应 `-Volumes-Iris-Data-------`。

## 三类记录

```json
{"type":"user","message":{"content":[{"type":"text","text":"用户原话"}]}}
{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"call_x","content":"...","is_error":true}]}}
{"type":"assistant","message":{"content":[
  {"type":"thinking","thinking":"..."},
  {"type":"text","text":"..."},
  {"type":"tool_use","id":"call_x","name":"Bash","input":{"command":"..."}}
]}}
```

用户对 AskUserQuestion 的回答通常在 `tool_result.content` 里：

```text
Your questions have been answered: "问题"="答案". You can now continue with these answers in mind.
```

它不在 `user.message.content[].text` 里。只 grep 用户 text 会得到 0 命中。

## 时间线脚本

```python
import json
import sys
from pathlib import Path

path = Path(sys.argv[1])
records = []
for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
    try:
        records.append((number, json.loads(line)))
    except json.JSONDecodeError:
        continue

tools = {}
for _, record in records:
    if record.get("type") != "assistant":
        continue
    for block in record.get("message", {}).get("content", []) or []:
        if isinstance(block, dict) and block.get("type") == "tool_use":
            tools[block["id"]] = block.get("name")

for number, record in records:
    if record.get("type") != "user":
        continue
    for block in record.get("message", {}).get("content", []) or []:
        if not isinstance(block, dict):
            continue
        if block.get("type") == "text":
            print(f"[{number}] user: {block.get('text', '')[:500]}")
        elif block.get("type") == "tool_result":
            name = tools.get(block.get("tool_use_id"), "?")
            body = block.get("content")
            if not isinstance(body, str):
                body = json.dumps(body, ensure_ascii=False)
            flag = " ERROR" if block.get("is_error") else ""
            print(f"[{number}] {name}{flag}: {body[:500]}")
```

先用它打印时间线，再用关键词缩小范围。不要一次把 10 MB 日志全部读进上下文。

## 关键词

- 用户纠正：`与预期不符`、`为什么有两个`、`高度不一致`、`实际设计是怎样的`、`不对`、`错了`。
- 失败：`is_error`、`Error:`、`未通过`、`失败`、`timeout`。
- 修复：`Edit`、`Write`、`position:relative`、`node --check`、`被修改`。
- 截图：`screenshot`、`截图`、`stale`、`过期`、`上一帧`。

命中行号后只读前后各 30–80 行。用户原话、根因、修法、复测结果通常在同一段。

## 证据表

| 时间 | 位置 | 原话/工具输出 | 根因 | 修法 | 复测 |
|---|---|---|---|---|---|
| 2026-10-26 07:57 | 0f8980f7 line 1575 | “为什么展开有两个图标…高度不一致？” | 修复只写在一个变体 | 共享状态类 + 遍历断言 | good 页 `ok:true` |

一条证据一行。无法核实的写“未验证”，不要用推测填空。

## 使用次数

只信 `~/.qoder-cn/skill-usage.json` 的 `usageCount`。它只统计正式 `Skill` 调用，不包含在会话里被提及、被读取、被当成模板的次数。

```json
{"visual-confirmation-loop": {"usageCount": 2, "lastUsedAt": 1792998008423}}
```

不要把摘要里的“用了很多次”改写成“15+ 次”。

## 隐私

会话日志可能含路径、令牌、客户数据。只提取需要的行，不要把整份日志粘进 Skill 或最终回复。
