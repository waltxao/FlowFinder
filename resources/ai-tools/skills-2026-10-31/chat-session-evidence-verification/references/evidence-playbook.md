# 会话证据取证手册

本文件是 `chat-session-evidence-verification` 的参考资料：只读核对 Qoder 来源会话，输出可复算的证据台账。

## 1. read_chat_session 的边界

| 参数 | 作用 | 实测限制 |
|---|---|---|
| `sessionId` | 会话 ID | 必填 |
| `voiceSessionId` | 只看某个语音会话 | 可选 |
| `turnLimit` | 最近用户轮数 | 1–20，默认 5 |
| `includeToolOutputs` | 是否带工具输出 | 默认 false |
| `maxOutputCharsPerItem` | 每条预算 | 200–8000，默认 2000 |

- 没有 `offset`、`before`、`after` 等翻页参数。
- 单次返回超过约 25k token 会被截断，并给出 `Full output has been saved to: <path>`。
- `hasMoreBefore: true` 只表示窗口外还有更早内容，继续用同样参数重试取不到。
- 返回是快照，不是全文；assistant 的总结不等于事实。

## 2. 截断判定与回退

按顺序判断，命中任一条件就直接读本地转录：

| 现象 | 处理 |
|---|---|
| 返回含 `[OUTPUT TRUNCATED ...]` + 落盘路径 | 先读落盘文件；不要用相同参数重试 |
| `hasMoreBefore: true` 且目标轮次不在窗口 | 定位 `~/.qoder-cn/projects/*/<sessionId>.jsonl` |
| 只有结论、没有用户原话 | 同上 |
| 需要某次工具调用的完整参数或报错 | 同上 |
| 落盘文件也没有目标轮次 | 报告缺口，禁止补写 |

定位命令：

```bash
find ~/.qoder-cn/projects -name "<sessionId>.jsonl"
# 找不到再放宽
find ~/.qoder-cn/projects -name "<sessionId>*.jsonl"
```

目录名是工作区路径的转义形式，含中文时不可猜。例如 `/Volumes/Iris-Data/文件管理系统` 对应 `-Volumes-Iris-Data-------`。

## 3. 转录结构（实测）

每行一个 JSON 对象，`type` 可能是 `user`、`assistant`、`attachment`、`active-leaf`、`file-history-snapshot` 等；只处理 `user` 与 `assistant`。

```json
{"type":"user","timestamp":"...","message":{"role":"user","content":[
  {"type":"text","text":"用户原话"}
]}}
{"type":"user","message":{"content":[
  {"type":"tool_result","tool_use_id":"call_x","content":"...","is_error":true}
]}}
{"type":"assistant","message":{"content":[
  {"type":"text","text":"..."},
  {"type":"tool_use","id":"call_x","name":"Bash","input":{"command":"..."}}
]}}
```

要点：

- `message.content` 既可能是字符串，也可能是块数组；两种都要处理。
- `tool_result.content` 既可能是字符串，也可能是块数组；块数组要拼接 `text`/`content`。
- `is_error` 是可选项，缺失表示 false，不要用 `is_error == false` 过滤。
- 用户对 `AskUserQuestion` 的回答在 `tool_result` 里：

```text
Your questions have been answered: "问题"="答案". You can now continue with these answers in mind.
```

- 只有 `tool_use_id` 指向 `AskUserQuestion`，或内容以该句开头时，才归类为 `ask_answer`；Bash 输出里也可能包含这句话，不能只按子串判断。
- `thinking` 块默认不提取；需要时单独搜 `reasoning`/`thinking`。

## 4. 脚本

`scripts/extract_session_evidence.py` 只读、流式、有界输出。

```bash
# 按会话 ID 自动定位
python3 scripts/extract_session_evidence.py \
  --session <sessionId> \
  --keywords "OUTPUT TRUNCATED,hasMoreBefore" \
  --around 1 --limit 40

# 明确指定转录
python3 scripts/extract_session_evidence.py --jsonl /path/to/<sessionId>.jsonl \
  --keywords "确认UI,逐一调整" --format json

# 只看用户原话与问卷回答
python3 scripts/extract_session_evidence.py --session <sessionId> \
  --kinds user_text,ask_answer --limit 20
```

| 参数 | 默认 | 说明 |
|---|---|---|
| `--keywords` | 空 | 逗号分隔，中英文逗号均可；大小写不敏感；多词为 OR |
| `--kinds` | 全部 | `user_text`、`assistant_text`、`tool_use`、`tool_result`、`ask_answer` |
| `--around` | 1 | 每个命中前后附带的记录数 |
| `--limit` | 60 | 全局输出上限 |
| `--max-chars` | 400 | 每条输出字符上限 |
| `--format` | text | `text` 或 `json` |

输出行格式：

```text
*[29] tool_result(mcp_call) | 2026-10-26T23:16:26.847Z | [OUTPUT TRUNCATED ...]
```

- `*` 表示关键词直接命中；无 `*` 的是 `--around` 上下文。
- `ERROR` 表示 `is_error` 为真。
- 退出码：`0` 有输出；`2` 找不到/无法读取转录；`3` 没有命中。
- 无 `--keywords` 时选中全部记录，`matched` 等于记录数。

## 5. 关键词包

| 目标 | 关键词 |
|---|---|
| 截断/窗口 | `OUTPUT TRUNCATED`、`hasMoreBefore`、`Full output has been saved to` |
| 用户纠正 | `与预期不符`、`为什么有两个`、`高度不一致`、`实际设计是怎样的`、`太过草率`、`不对`、`错了` |
| 问卷回答 | `Your questions have been answered` |
| 失败 | `is_error`、`Error:`、`未通过`、`失败`、`timeout` |
| 修复 | `Edit`、`Write`、`patch`、`重新运行`、`复测` |
| 验证/产物 | `PASS`、`RESULT: ALL PASS`、`docs/`、`.md`、绝对路径 |
| 隐私风险 | `token`、`api_key`、`password`、`secret` |

命中后只读前后各 1–3 条记录；需要完整段落时再单独 `Read` 指定行区间，不整份倾倒。

## 6. 被引用产物回磁盘核对

assistant 声称「已写入」「已存在」「已验证」的路径，引用前逐条检查：

```bash
while read -r p; do
  [ -e "$p" ] && echo "PASS  $p" || echo "MISS  $p"
done <<'EOF'
/absolute/path/one.md
/absolute/path/two.md
EOF
```

- 文档还要看内容锚点：`wc -l`、`grep -n '^## '`、`grep -n '<关键结论>'`。
- 目录生成时间、`git log`、文件行数只能证明「存在」，不能证明「内容如声称」。
- 路径带空格或中文时加引号；`[ -e ]` 对文件与目录都成立，需要区分时用 `[ -f ]`。
- 未检查的路径写「未核实」，不得写成「已确认存在」。

## 7. 三段式台账

最终报告固定三栏，顺序不能打乱：

```markdown
## 已核实
| 证据类型 | 位置 | 原文或输出 | 说明 |
|---|---|---|---|
| 用户原话 | <session>.jsonl L1660 | 「……」 | 直接读出 |

## 与声称冲突
| 声称 | 位置 | 实测 | 差异 |
|---|---|---|---|
| 「已完成」 | assistant 总结 | 工具结果为 failed / 文件不存在 | 需修正结论 |

## 未读（含原因）
| 范围 | 原因 | 影响 |
|---|---|---|
| L1–L800 | hasMoreBefore=true，未继续解析 | 早期决策未核实 |
```

规则：

- 证据优先级：用户原话 > 工具输出 > assistant 总结。
- 每条证据必须带可复算的位置（行号、路径、命令）。
- 推断写成「未核实」，不要填空。
- 与声称冲突时保留双方原文，不改写用户或 assistant 的话。

## 8. 失败对照表

| 现象 | 根因 | 处理 |
|---|---|---|
| `read_chat_session` 只给近期窗口 | 有界快照，无翻页游标 | 改读 `.jsonl`，不要反复调大 `turnLimit` |
| 截断但没给落盘路径 | 上层裁剪 | 降低 `turnLimit`/`maxOutputCharsPerItem` 重读一次 |
| grep 用户 text 为 0 | 纠正在 AskUserQuestion 的 `tool_result` 里 | 三类记录一起扫 |
| `ask_answer` 误判 | Bash 输出含问卷答案文本 | 同时校验工具名或开头 |
| `records` 与文件行数不符 | 只统计 user/assistant 消息 | 看 `total_records`，不要把行数当消息数 |
| 转录找不到 | 会话在不同工作区目录 | 用 `find ~/.qoder-cn/projects -name`，不要猜目录名 |
| 多个转录匹配 | 同一 ID 出现在多个目录 | 用 `--jsonl` 明确指定 |
| 巨量日志卡住 | 整份读入上下文 | 用脚本 + `--keywords` + `--limit` 定点查看 |
| `grep` 退出 1 | 没有匹配 | 用 `|| true`，不当成文件损坏 |
| 产物存在但内容不符 | 只看 `test -e` | 加 `wc -l`、标题/结论锚点检查 |

## 9. 隐私

转录可能包含绝对路径、令牌、客户数据与完整文件内容。

- 只提取需要的那几条，不把整份日志粘进 Skill 或回复。
- 引用路径时优先给仓库内相对路径；确实需要绝对路径时，确认不含用户名、令牌。
- 发现疑似密钥时只报告「位置 + 类型」，不复述值。

## 10. 与相邻技能的分工

| Skill | 负责 |
|---|---|
| `chat-session-evidence-verification` | 只读取证、产物核对、三段式台账 |
| `session-skill-update` | 把会话沉淀为 Skill：方案、确认、备份、写入、校验 |
| `skill-update-evidence-loop` | 更新 Skill，并对 `references/` 里的 HTML/JS 做运行时断言 |
