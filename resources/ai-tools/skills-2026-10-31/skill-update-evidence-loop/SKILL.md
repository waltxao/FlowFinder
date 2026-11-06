---
name: skill-update-evidence-loop
description: "从会话原始记录取证来创建或更新 Qoder Skill：先核实用户纠正、失败原因和已验证步骤，再按 skill-creator 改稿；写入后抽取 references 中的 HTML/JS 片段做静态检查，并用坏/好两套 mock 在真实浏览器跑状态与几何断言，骨架自身违规时修正后复测。用于 read_chat_session 截断或无翻页、用户原话藏在 tool_result、需要从会话定位失败证据、更新已有 Skill，或 references 含可运行 HTML/JS 骨架时。"
---

# Skill Update Evidence Loop

## 目标

把会话里“发生过什么”变成可复核的证据，再变成 Skill 规则。先取证、再改稿、最后用静态检查和真实浏览器断言验收；没有跑通的步骤标成“未验证”，不写成“已完成”。

## 何时使用

- 用户要求根据某个会话创建或更新 Skill。
- `read_chat_session` 只返回一段窗口，或摘要提到用户纠正/失败/已验证，但缺少原话与工具输出。
- 更新已有 Skill，需要保留有效规则并补入真实踩坑。
- `references/` 里有 HTML/JS 骨架或脚本，需要确认语法、状态和几何都成立。
- 不适用：没有可执行片段、也不需要会话取证的纯文案 Skill；只做第 0–4 步即可。

## 核心循环

### 0. 先加载 skill-creator，并检查目标

调用 `Skill(skill-creator)`。若目标目录已存在，完整读取 `SKILL.md` 与 `references/`，列出要保留的规则；`create` 遇到同名目录时不得覆盖，改为更新或换名。

### 1. 取证：先拿原始记录

调用 `read_chat_session`，需要工具输出时传 `includeToolOutputs: true`、`turnLimit: 20`、`maxOutputCharsPerItem: 8000`。

该工具只返回有界快照，schema 没有 offset/before 游标；出现以下任一情况，直接解析本地 jsonl：

- 消息被截断、缺少目标轮次，或 `hasMoreBefore: true`；
- 摘要里只有结论，没有用户原话；
- 需要看某次工具调用的完整参数或报错。

路径：`~/.qoder-cn/projects/<workspace>/<sessionId>.jsonl`。先 `find ~/.qoder-cn/projects -name "<sessionId>*.jsonl"`，不要猜目录名。

三类记录都要看：

1. `type: "user"` 的 text；
2. `type: "user"` 的 `tool_result`——用户对 AskUserQuestion 的回答常在这里，形如 `Your questions have been answered: "问"="答"`，不在 user text 里；
3. `type: "assistant"` 的 `tool_use` 与对应 `tool_result`——失败、报错、修复和复测证据都在这里。

先建 `tool_use_id → tool name` 映射，再按关键词（用户原话、`Error`、`未通过`、`截图`、`absolute`、`两个图标`）定位行号，只读前后文，不把整份日志倒进上下文。

每条证据写成一行：时间 / 位置 / 用户原话或工具输出 / 根因 / 修法 / 复测结果。无法核实的写“未验证”，不写入规则。

调用次数只信 `~/.qoder-cn/skill-usage.json` 的 `usageCount`；不要用“多次”“15+ 次”替代计数。

### 2. 归纳成可执行规则

每个用户纠正对应一条规则，包含四段：症状、根因、修法、验证。保留用户原话作为触发词；把“本次项目的具体常量”和“通用规则”分开写。合并同类项，删掉重复的“注意”“小心”。

### 3. 改稿

按 skill-creator 的标准流程写 `SKILL.md`、`references/`、`scripts/`：

- 保留已有有效规则，不因为新增一节重写全文。
- `SKILL.md` 控制在 500 行内；长脚本、模板和断言放 `references/`。
- 新规则必须有对应的检查项或断言；只写原则、不写验证的规则视为未完成。
- 脚本输出短 JSON 或单行结论，失败时给出具体字段，不打印整段堆栈。

### 4. 静态验证

运行 `python3 scripts/verify_skill.py <skill-dir>`。它检查 frontmatter、`name`、单行 `description`（≤1024）、fences 配对、未完成标记、引用文件存在；抽取 `js` 与 `html` 代码块，跑 `node --check` 和 HTML 标签平衡。

静态检查通过只证明语法和结构，不证明状态、几何或交互。`references/` 有 HTML/JS 时继续第 5 步。

### 5. 运行时验证：坏页、好页、真实骨架

先按 `references/snippet-verification.md` 从骨架派生两个最小页：

- **bad**：故意违反每条规则（重复资产、42px 圆钮、绝对定位无祖先、标签压住手柄）。
- **good**：修正这些违规，其他不变。

用浏览器 MCP 打开 bad，在**同一次** `evaluate_script` 内完成：

1. 逐个点击全部控件，包括按钮内的 SVG/文字子元素；
2. 断言根节点 `data-active-*` 与 `aria-pressed` 变化；
3. 读每个变体容器的 `getBoundingClientRect()`，断言高度 > 0；
4. 断言同一状态内资产只出现一次、相邻控件等高（误差 < 1px）、无溢出/遮挡；
5. 等重绘：`requestAnimationFrame` 两次，有过渡再等 150–300ms；
6. 截图放在断言之后。

bad 必须失败，并报出具体字段（如 `singleAsset:false`、`sameHeight:false`）；good 必须返回 `{"checked":N,"ok":true}`。两者都通过说明断言没有覆盖规则，先补断言。

再把 `references/` 里的真实骨架单独渲染，跑同一组几何断言。骨架自身违规就改骨架，然后重跑 bad、good、真实三层。截图与断言不一致时以断言为准，重新截图；截图不能单独作为证据。

### 6. 收尾

重新读取实际文件，报告：frontmatter、行数、引用是否存在、静态检查输出、浏览器断言 JSON。没有实际跑通的步骤写“未验证”并说明原因，不宣称已创建或已更新。

## 取证速查

| 目标 | 做法 |
|---|---|
| 找会话文件 | `find ~/.qoder-cn/projects -name "<sessionId>*.jsonl"` |
| 用户原话 | 读 `user.message.content[].text` |
| 问卷回答 | 读 `user.message.content[].tool_result.content` 里的 `Your questions have been answered` |
| 工具名 | 先扫 `assistant.message.content[]` 的 `tool_use`，建 `id → name` |
| 失败证据 | 搜 `is_error`、`Error:`、`未通过`、`失败` |
| 修复证据 | 搜 `Edit`、`Write`、`position:relative`、`node --check` |
| 使用次数 | `~/.qoder-cn/skill-usage.json` 的 `usageCount` |

## 断言清单

- [ ] 每个控件都点过，含 SVG/文字子元素。
- [ ] 根节点 `data-active-*` 与 `aria-pressed` 确实变化。
- [ ] 每个变体容器 `width/height > 0`。
- [ ] 同一状态内同一资产只出现一次。
- [ ] 相邻控件等高/同宽，误差 < 1px。
- [ ] 无横向溢出；文字 `scrollHeight == clientHeight`；标签不与相邻控件矩形相交。
- [ ] 点击、断言、重绘等待、截图在同一次执行内。
- [ ] bad 页失败、good 页通过、真实骨架通过。
- [ ] 静态检查通过；引用文件存在。
- [ ] 未验证项已标注，没有写成已完成。

## 关键实现坑

### read_chat_session 不是全文

**症状**：只拿到最近一段，`hasMoreBefore: true`；换 `turnLimit` 也拿不到更早内容。

**根因**：它返回有界快照，参数只有 `sessionId`、`voiceSessionId`、`turnLimit`、`includeToolOutputs`、`maxOutputCharsPerItem`，没有翻页游标。

**修法**：解析本地 jsonl；不要反复重试同一个窗口。

### 只扫 user text 会漏掉纠正

**症状**：grep 用户消息 0 命中，但用户明明打回过。

**根因**：纠正写在 AskUserQuestion 的 tool_result 里，形如 `"问"="答"`。

**修法**：user text、tool_result、assistant tool_use 三类一起扫。

### 静态检查通过，骨架仍然违规

**症状**：frontmatter、fences、JS 语法、HTML 标签平衡全过；校正图却把折叠药丸放进展开卡片，标签压住手柄。

**根因**：标签平衡只证明嵌套合法，不证明状态和几何正确。

**修法**：把 `references/` 的骨架当产品测，跑几何断言；发现违规改骨架，再重跑三层。

### 坏页不失败，等于断言无效

**症状**：bad 和 good 都通过。

**根因**：断言没有覆盖要防的规则，或选择器没命中真实元素。

**修法**：bad 页必须精确报出预期字段；报不出就先改断言。

### 截图过期

**症状**：状态查询是 A，截图仍是 B。

**根因**：点击与截图分在不同调用，截图捕到上一帧；有过渡时更明显。

**修法**：点击、断言、`rAF×2`/180ms、截图放在同一次执行；以断言为准。

## 资源

- `references/session-evidence.md`：jsonl 结构、取证命令、证据表模板、使用次数口径。
- `references/snippet-verification.md`：bad/good mock、同一次执行的断言模板、真实骨架重测步骤。
- `scripts/verify_skill.py`：静态检查与片段抽取。
