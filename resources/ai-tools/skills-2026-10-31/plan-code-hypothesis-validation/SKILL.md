---
name: plan-code-hypothesis-validation
description: 把实施计划里嵌入的代码当作「待验证假设」而不是可直接照抄的成品：写计划时标注每段代码的隐含假设与判别性测试；执行时（writing-plans + subagent-driven-development）要求实现者先在计划代码原样上跑 RED/反事实探针证明其成立，发现缺陷时带证据最小偏离并在报告单列；控制者按规格逐条裁定、记台账（plan-mandated finding → ruling）并回写计划 errata。用于计划含完整代码块、计划自带测试与代码互相矛盾、照抄计划后测试失败、平台缓存/路径规范化/资源标志/FFI 口径导致计划代码失真，或需要把「计划代码已验证/已偏离」写进 SDD 简报、报告与台账时。
---

# 计划代码先验证（Plan Code as Hypothesis）

## 概述

计划里的代码块是作者写计划时的推理结果，不是经过执行的规格。把它当成品直接转写，会把作者的假设变成实现者的缺陷。本 Skill 给 writing-plans 和 subagent-driven-development 补上缺失的一环：每段计划代码先被证伪或证实，再被采用；偏离有证据，裁定有台账。

## 何时使用

- 实施计划的每个任务都带完整实现代码或测试代码，准备交给实现者照抄。
- 计划自带的测试可能与计划代码矛盾，或测试无法区分正确与错误实现。
- 实现者报告“按 brief 原样实现后测试失败”。
- 计划代码依赖平台语义：缓存、路径规范化、资源标志、线程/actor、FFI 口径、失败清理。
- 需要把“某段计划代码已验证 / 已偏离”写进 SDD 简报、report 或 progress.md 台账。
- 已有 plan-mandated finding 需要裁定。

不适用：无代码块的纯文字计划；与计划执行无关的单点 bug 调试（走 systematic-debugging）；已实现代码的常规评审。

## 权威顺序

规格 > 计划 > 计划里的代码。计划代码只是论证材料。

当 subagent-driven-development 把“计划含完整代码”视为 transcription、建议用最低档模型时，以本 Skill 为准：转写前必须先验证；发现缺陷时升级模型并单独计成本。

## 五条硬规则

1. **计划代码 = 待验证假设。** 不得因为“计划这么写”就跳过验证，也不得因为“计划这么写”就保留缺陷。
2. **RED 必须判别性。** 测试要能在“看似合理的错误实现”上失败或给出不同观测；编译失败只证明接口不存在，不算行为验证。
3. **偏离带证据、最小化、单列。** 每条偏离给出命令、失败输出、最小修法和影响面；不得顺手重构或扩大范围。
4. **禁止为迁就代码改弱测试，也禁止为通过测试改坏规格。** 测试非判别性时补用例，不是删断言。
5. **裁定必须落台账并回写计划。** 只改代码不改计划，二次执行会再次引入同一缺陷。

## 写作阶段：把代码标成假设

叠加在 writing-plans 上，不改其结构。

### 计划头加 banner

在 Global Constraints 之后加：

```markdown
> **Plan-code status:** 本计划内所有代码块是未验证假设。执行者必须先按本任务的
> `Discriminator` 在计划代码原样上取得 RED 或明确的通过证据，才可转写；
> 偏离须带命令与输出，并由控制者裁定。
```

### 每个任务加两行

```markdown
**Plan-code risks:** [平台缓存 / 路径规范化 / 资源标志 / 线程 / FFI 口径 / 失败清理 中命中的项，没有就写“无”]
**Discriminator:** [哪条用例会在某种看似合理的错误实现上失败；给不出就补一条]
```

### 自审新增第 4 项

对每个 snippet 问：“哪种自信但错误的实现能通过这些测试？”能回答，就补一条判别用例。

修复既有行为的任务，计划测试必须包含“旧实现跑新测试会 RED”的反事实用例；只测新 helper 的单元测试不算行为验证。

## 执行阶段：控制器

### 预检

在 SDD 的预检表后，逐任务追加以下四项；任一项为“否”就先补 brief 或先裁定，再派发：

1. 计划测试能否在计划代码原样上失败？（断言值是否错误实现也能满足）
2. 计划代码与自身测试的索引、过滤、类型是否一致？（API 存在性检查不算自洽检查）
3. 计划代码依赖的平台语义是否已列为假设？
4. 修复既有行为的任务是否有旧实现反事实测试？

### 简报加固定条款

把以下块原样放进 task brief：

```markdown
## Plan-code validation (binding)

The plan's code blocks are hypotheses, not authority. The spec is binding.

Before transcribing any plan-provided implementation:
1. List its implicit assumptions (platform caching, path normalization,
   resource flags, threading, FFI parity, failure cleanup).
2. Run a discriminating test against the plan's code as written
   (scratch copy or temporary revert). A compile error alone does not count.
3. If it fails: make the minimal correction, keep a counterfactual test
   (plan code RED, corrected code GREEN), and report each deviation under
   "Plan-code validation" with command, output, and impact.
4. If it passes: transcribe it and keep the discriminating test.

Do not weaken a test to match the plan, do not expand scope beyond the
defect, and do not hide a deviation inside general concerns.
```

### 纠正成本模型

- 完整计划代码不等于纯转写。最低档模型只在 brief 含上述条款、且实现者被要求执行验证时可用。
- 验证发现缺陷时，用标准档模型做修正；这一轮不计入原“转写”成本。
- 不要把验证外包给审查者：审查者只看 diff，看不到“计划代码原本就是错的”。

### 收到报告后

1. 逐条读 `Plan-code validation`，缺证据的退回补证据。
2. 按规格裁定，不按“计划写过”裁定。
3. 先记台账，再派修复或 follow-up。
4. 回写计划 errata（见下）。

### 审查者职责

让任务审查者独立验证偏离是否必要：读调用时序、平台语义或反事实测试，不信实现者的理由。偏离必要就判“必要修正”，不判“超范围”。

## 实现者协议

### Step 0：列假设

从计划代码里列出 3–6 条隐含假设，按风险排序：平台缓存 > 路径规范化 > 资源标志语义 > 线程/actor > FFI 口径 > 失败清理。

### Step 1：在计划代码原样上取证

先把计划代码按原样落盘（临时还原、scratch 副本或独立探针），再跑判别测试。不要先按自己的理解改好再跑。

记录：命令、失败用例名、失败计数、关键输出。

### Step 2：失败时最小修正

- 只改造成缺陷的那一处，不改周边结构。
- 保留反事实证据：计划代码 RED，修正代码 GREEN。
- 保留或新增判别测试，防止回归。
- 在报告单列偏离，不写进泛泛的 concerns。

### Step 3：通过时照抄并保留测试

计划代码通过判别测试后按原样转写，保留判别测试作为回归。

### Step 4：无法在本任务内验证时如实标注

需要真机、TCC、外部卷、挂载或人工授权才能验证的，标 `unverified` 并写阻塞原因；不要把它算作已验证。

### 禁止

- 用编译错误冒充行为验证。
- 只跑计划自带测试就宣布通过（除非已证明测试有判别力）。
- 为通过而改弱、删除或跳过测试。
- 静默“顺手改进”计划代码，超出缺陷的最小修复。
- 发现规格冲突时自行改规格；应报告并等待裁定。

### 报告格式

在 report 里加：

```markdown
## Plan-code validation

| # | Plan location | Assumption | Evidence (command + result) | Deviation | Impact | Status |
|---|---|---|---|---|---|---|
| 1 | Task N Step M | ... | `...` -> 3/5 failed | ... | ... | verified / corrected / unverified (reason) |
```

## 裁定分类与台账

### 四类裁定

| 类型 | 判定 | 动作 |
|---|---|---|
| plan defect | 计划代码错，规格对 | 本任务内立即修，记台账 |
| spec conflict | 计划测试或代码与规格冲突 | 以规格为准，改写计划测试与代码，记台账 |
| pre-existing outside diff | 真问题但不在本任务 diff | 立 follow-up 任务，不在本任务扩大 |
| defer with gate | 暂不修 | 写明由哪个任务/哪项真机检查兜底，以及代价 |

### 台账行格式

```markdown
Task N: plan-mandated <finding> — <one-line description>
Task N: Ruling: <decision>. Why: <spec/text reason>. Cost if wrong: <...>. Action: <fix now | follow-up Task M | defer to gate G>.
```

`Why` 写规格依据，`Cost if wrong` 写选错的后果。两者都缺的裁定视为未完成。

### 回写计划

裁定改变计划代码或测试时，同一轮内回写：

- 在计划末尾加 `## Errata`，逐条写“原计划位置 → 裁定 → 现行做法 → 台账行号”；或
- 就地改 snippet，并标注 `superseded by ruling at progress.md:NN`。

计划是历史记录时用 errata，不静默改正文。回写前先确认计划文件在版本控制中的状态，避免覆盖他人未提交的修改。

## 证据标准

接受：

- 测试名 + 命令 + 失败计数（例：`Executed 5 tests, with 6 failures`）。
- 探针输出：旧值 / 新值、删除前后差异。
- 反事实运行：旧实现跑新测试 RED。
- 审查者独立代码核对：调用时序、标准库行为、FFI 源实现。

不接受：

- “看起来对”“和 Rust 一致”“之前一直这样”。
- 测试全绿但测试非判别性。
- 只凭推理断言平台行为。
- “计划这么写”。

## 快速清单

- [ ] 计划头有 plan-code banner。
- [ ] 每个任务有 Plan-code risks 和 Discriminator。
- [ ] brief 含 Plan-code validation 条款。
- [ ] 实现者在计划代码原样上跑过判别测试。
- [ ] 每条偏离有命令、输出、影响面。
- [ ] 报告有 Plan-code validation 表。
- [ ] 每条 finding 有 ruling（含 Why 与 Cost if wrong）。
- [ ] 计划已回写 errata 或就地标注。

## Resources

- `references/evidence-log.md`：本 Skill 的 5 个已验证事件（计划位置、失败机制、原始输出、裁定行号）与事实边界。需要溯源或怀疑规则过严时先读它。
