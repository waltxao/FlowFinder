# B3 标签系统 · 设计规格

- 日期：2026-10-30
- 状态：设计已分节冻结，待规格复核
- 关联：`docs/SPEC-2026-10-26-V1-REDESIGN.md` §12 B3、`docs/design/mocks/ff-tag-manager-tab.html`、`ff-tag-sync.html`
- 批次：B3（标签系统 + 标签管理标签页 + 规则面板 + Finder 同步 + 智能文件夹）

## 1. 目标

把现有「TagCatalog + 双 xattr + 无中央管理页」的标签能力升级为：

1. 单一真值的 Finder 标签读写与同步；
2. 可管理的标签库（新建/重命名/合并/删除/改色）与全库计数；
3. 按目录自动运行的标签规则，带命中预览、变更清单与可选历史撤销；
4. SMB/无 xattr 卷的会话内降级；
5. 标准 `.savedSearch` 智能文件夹，与 Finder/Spotlight 互通。

## 2. 范围

### 包含

- 固定 7 色 + 无色，取消自定义取色；存量颜色迁移。
- 原生 xattr 单源；修正 Finder 颜色索引映射。
- 标签管理工具标签页（窄 416 / 宽 800×560）：列表、详情、新建、合并、删除。
- 规则面板：标签详情内规则 + 跨标签「全部规则」汇总 + 运行历史与撤销。
- FSEvents 同步：外部标签修改/改名提示、文件移动/改名索引迁移。
- SMB/无 xattr/只读卷：会话内覆盖层 + 提示。
- 智能文件夹：标准 `.savedSearch` 读写、侧栏区块、从搜索保存、Spotlight 实时求值。

### 不包含

- 自定义标签颜色、iCloud 自定义同步（仅随 Finder/Spotlight 原有能力）。
- 全盘标签扫描/全库重建索引。
- Rust 侧标签/规则实现（本批 Swift-first，Rust 仅继续提供目录枚举）。
- 智能文件夹的写入操作（成员只读，不可拖入）。
- 标签管理页之外的设置页 B5 重设计。

## 3. 已冻结决策

| # | 决策 | 结论 |
|---|---|---|
| D1 | B3 范围 | 标签页 + 规则 + Finder 同步/SMB 降级 + 智能文件夹 |
| D2 | 颜色 | 全部迁到 Finder 7 色 + 无色；取消自定义 |
| D3 | 规则作用域 | 按目录自动运行（目录加载 + FSEvents 防抖）；`targetFolders` 为空 = 所有已浏览目录 |
| D4 | 规则条件/动作 | 类型/扩展名、名称包含、大小区间、修改时间区间、路径包含、已带/未带标签；动作加/移除标签 |
| D5 | 撤销 | 保留最近 20 次运行；可选任一次撤销；冲突项跳过并列出；规则按列表顺序，后规则覆盖先规则 |
| D6 | 外部改名 | FSEvents 检测 + 「改名为/合并到/忽略」提示；文件移动/改名迁移索引 |
| D7 | SMB 降级 | 会话内可见，不落盘，重启即失；每卷每会话提示一次 |
| D8 | 智能文件夹存储 | 标准 `~/Library/Saved Searches/*.savedSearch` |
| D9 | 智能文件夹求值 | Spotlight（NSMetadataQuery）全局求值；未索引卷不可用 |
| D10 | 合并/删除 | 规则随标签迁移/删除；合并重复规则跳过并提示 |
| D11 | 计数 | 全库异步（索引 ∪ Spotlight），完成前显示「…」 |
| D12 | 智能文件夹创建 | 搜索结果一键保存 + 侧栏新建/编辑条件 |
| D13 | 规则入口 | 标签详情内 + 全局汇总；设置「标签规则」直达汇总 |
| D14 | 实现路径 | A：Swift 优先；原生 xattr 单源；JSON 存储；NSMetadataQuery；FSEvents |

## 4. 数据模型与存储

### 4.1 标签身份与颜色

- **身份 = 规范化名称**：trim、大小写不敏感比较；显示保留原始大小写。`id` 仅用于 UI diff，不作为文件侧真值。
- **颜色枚举 `TagColor`**（Finder 索引）：
  - `0 无色 / 1 灰 / 2 绿 / 3 紫 / 4 蓝 / 5 黄 / 6 红 / 7 橙`
  - 每个有彩色对应固定展示 hex；`无色`不显示色点/使用中性样式，不允许任意 hex。
- **必须修正现有 bug**：`TagBridge` 现按「1=红…7=灰」写入，与 macOS 真实顺序相反，Finder 会显示错误颜色。B3 改为上表，并迁移存量。

### 4.2 文件侧单一真值

- 只读写 `com.apple.metadata:_kMDItemUserTags`：binary plist 字符串数组，每项 `名称\n颜色索引`。
- **停止写入** `com.flowfinder.tags`；旧自有 xattr 仅作迁移来源：
  - 读到旧格式 → 名称去重、颜色映射最近 7 色 → 写原生 xattr → 可写时 best-effort 删除旧 xattr。
- 标签顺序以原生数组顺序为准。

### 4.3 标签库

`~/Library/Application Support/FlowFinder/Tags/TagLibrary.json`

```
{ "version": 1,
  "tags": [ { "name": "工作", "color": 6, "createdAt": ..., "order": 1 } ] }
```

- 默认标签：重要=红(6)、工作=蓝(4)、个人=绿(2)。
- 首次启动从 `FFUserDefaultsKeys.sidebarTags` 迁移；颜色映射最近 7 色。

### 4.4 规则

`Tags/rules.json`

```
{ "version": 1, "rules": [
  { "id": "...", "name": "PNG 加工作", "enabled": true,
    "tagName": "工作", "action": "add" | "remove",
    "targetFolders": [],            // 空 = 所有已浏览目录；否则前缀匹配
    "conditions": {
      "extensions": ["png"], "nameContains": "报表",
      "sizeMin": null, "sizeMax": null,
      "modifiedAfter": null, "modifiedBefore": null,
      "pathContains": null,
      "hasTag": null, "missingTag": null
    } } ] }
```

- 条件均为可选，全部为空 = 匹配所有文件（编辑器需警告）。
- 执行顺序 = 数组顺序；同一文件同一标签以最后命中的规则为准。
- 规则归属一个标签；加/移除动作只作用于该标签。

### 4.5 运行记录

`Tags/runs.json`，保留最近 20 条：

```
{ "id": "...", "startedAt": ..., "folder": "...", "trigger": "auto"|"manual",
  "changes": [ { "path": "...", "tag": "工作", "before": false, "after": true } ],
  "status": "applied"|"partial"|"undone", "conflicts": 0 }
```

- 一次运行 = 一次目录加载或一次 FSEvents 防抖批次内的全部规则变更。
- 撤销：逐项要求「当前值 == 该次运行后的值」才回滚；否则计入冲突跳过。

### 4.6 会话覆盖层

- 内存 `[volumeIdentity: [path: Set<String>]]`；不落盘。
- 仅在该卷 xattr 写入失败（SMB/只读/不支持）时启用。
- 读取：xattr 失败且有覆盖层时合并返回。

### 4.7 智能文件夹

- 文件：`~/Library/Saved Searches/<名称>.savedSearch`。
- 条件：名称包含、类型/扩展名、大小区间、修改日期区间、标签（多选时要求**包含全部所选标签**，AND 语义）。
- 同时生成标准 Spotlight 查询键（`kMDItemFSName`、`kMDItemContentType`、`kMDItemFSSize`、`kMDItemFSContentChangeDate`、`kMDItemUserTags`）。
- 解析失败的文件在侧栏标注「无法读取」，不删除。

## 5. 服务与同步

### 5.1 TagService（门面）

职责：

- 读/写文件标签（缓存 + 后台预热；主线程零同步 xattr）。
- 标签库 CRUD：新建、重命名（重名即合并）、合并、删除、改色、排序。
- 计数：惰性异步聚合索引 ∪ Spotlight 路径集去重。
- 变更通知：文件标签变化、标签库变化、卷降级状态变化。
- 迁移：UserDefaults 标签库、旧自有 xattr、错误颜色索引修正。

所有 UI 只依赖 `TagService`，不再直接调用 `TagBridge/TagCatalog/TagIndexStore`。

### 5.2 Finder 同步

- 复用并扩展现有 FSEvents 目录监听（当前仅失效目录缓存）。
- 文件标签外部修改：失效该路径标签缓存 → 刷新列表标签/侧栏计数。
- **外部标签改名**：防抖 1s 后对比监听集内标签名集合：
  - 旧库标签在监听集所有文件上消失，且同时出现未知新名 → 提示「改名为… / 合并到… / 忽略」；
  - 确认改名：批量改写监听集内文件的原生标签；
  - 忽略：把新名补进标签库，旧名保留为 0 文件标签。
- **文件移动/改名**：将 `TagIndexStore` 旧路径迁移到新路径；删除清理；未监听范围靠下次浏览自愈，不做全盘扫描。

### 5.3 SMB / 无 xattr 卷

- 首次写入失败 → 标记该卷「仅本会话」。
- 写入内存覆盖层并立即生效；每卷每会话提示一次：
  「此卷不支持标签同步，标签仅本会话可见，Finder 不显示。」
- 只读卷文案区分「只读卷，标签仅本会话可见」。
- 重启覆盖层清空；读取时覆盖层为空则显示无标签。

### 5.4 规则引擎

- 纯 Swift `TagRuleEngine`：
  - `evaluate(entries:rules:) -> [TagChange]` 纯函数，便于单测；
  - 条件按 AND 组合；规则按顺序执行；`before/after` 基于同一文件当前标签集递推；
  - 动作 add：不存在才加；remove：存在才删；无变化不记变更。
- 触发：
  - 目录加载完成（可见条目集合）；
  - FSEvents 防抖批次（1s）后对该目录重跑；
  - 规则汇总页「立即运行」（后台，可手动对指定目录）。
- 上限：单次评估 ≤5000 项；超限跳过自动运行并提示，可手动后台运行。
- 每次运行写运行记录；有变更时文件区提示「已按规则更新 N 项 · 撤销」。
- 撤销：从最近 20 次中任选；逐项校验后回滚；冲突清单在 sheet 中列出。
- 预览：规则编辑 sheet「预览命中」只读求值当前目录，列出命中文件与将变化的标签。

### 5.5 智能文件夹

- `SmartFolderService`：读取/写入 `.savedSearch`、列出、创建、改名、删除。
- 打开：文件浏览型标签；`NSMetadataQuery` 监听全局结果，增量刷新列表。
- 未索引卷：打开时提示「该卷未建立 Spotlight 索引，智能文件夹结果不可用」。
- 只读成员：不可拖入/改名/删除成员；可打开、排序、批量操作（复制/移动/标签等仍作用于真实文件）。

## 6. 界面

### 6.1 标签管理标签页

- 工具标签，窄 416 / 宽 800×560，单实例；标题「标签管理」+「+ 新建」+ 分段「标签 / 全部规则」。
- 窄栏：列表 → 详情钻取（返回）；宽栏：左列表 + 右详情。
- 列表行 46pt：色点、名称、全库计数（未完成「…」）。
- 详情：名称、颜色 7+无色色板、概况文件数、Finder 显示（颜色 · 名称）、存储说明、自动规则列表、合并到…、删除标签。
- 新建 sheet：名称 + 颜色；重名拒绝。
- 合并 sheet：选择目标、显示影响文件数；源规则迁移到目标（重复规则跳过并提示）；源标签删除。
- 删除 sheet：显示影响文件数与规则数；连同规则删除。

### 6.2 规则

- 标签详情内：规则行（名称、条件摘要、动作、启用开关）+「新建规则」。
- 规则编辑 sheet：名称、动作、条件、目标文件夹、启用、预览命中。
- 全部规则汇总：跨标签列表 + 最近 20 次运行（时间/目录/变更数/状态/撤销）。
- 撤销冲突 sheet：列出跳过项与原因。

### 6.3 智能文件夹

- 侧栏新区块「智能文件夹」：行图标 + 名称；右键 打开/重命名/删除/在 Finder 中显示；「+」新建。
- 搜索结果「保存为智能文件夹」；编辑 sheet：名称 + 条件 + 实时命中数预览。
- 打开后文件列表标题显示名称与「智能」标记；空结果/未索引有对应状态页。

### 6.4 入口

- 设置「标签」组：标签管理器、标签规则（直达全部规则）。
- 侧栏标签区右键「管理标签…」。
- 工具标签落栏规则复用 B1 策略；已有实例则聚焦。

### 6.5 深色

- 标签管理页、规则编辑/汇总、智能文件夹新建/编辑与结果页纳入深色逐屏验收。

## 7. 错误处理与性能

- 主线程零同步 xattr；读取缓存 + 预热；计数/规则/智能文件夹全部后台。
- 规则单目录 ≤5000；FSEvents 1s 防抖；NSMetadataQuery 节流。
- xattr 失败/只读 → 会话覆盖层 + 提示（见 5.3）。
- 合并/删除不可达路径跳过并汇总。
- Spotlight 不可用 → 计数只算索引并标注；智能文件夹提示不可用。
- `.savedSearch` 解析失败跳过并标注。
- 运行记录 `partial` 状态与冲突清单。

## 8. 迁移

1. `sidebarTags` → `TagLibrary.json`；颜色映射最近 7 色；默认标签保留。
2. 旧自有 xattr：首次读到即迁移（名称合并、颜色映射、写原生、可写时删旧）。
3. 颜色索引修正：
   - 库内标签以「预期颜色」为准；App 首次读写某文件时用正确索引重写其原生标签；
   - 来自 Finder 的未知标签按原生索引（真实语义）为准，不猜测、不批量改写未触碰文件。
4. 智能文件夹不迁移旧数据（此前无实现）。

## 9. 测试与验收

### 单测

- 颜色索引 0–7 往返；hex↔index 映射与真实 macOS 顺序一致。
- 旧自定义色/8 色板 → 最近 7 色迁移。
- 旧自有 xattr 迁移（名称去重、颜色映射、删除）。
- 规则条件组合、加/删动作、顺序覆盖、`before/after` 递推。
- 运行记录撤销：全部成功、部分冲突、已撤销不可重复撤销。
- `.savedSearch` 编解码与条件→查询键映射。
- 会话覆盖层读写与重启清空语义（可注入时钟/存储）。
- 全库计数去重。

### 集成

- 临时文件 xattr 读写与 Finder plist 格式。
- FSEvents 外部改名提示、文件移动索引迁移。
- 注入失败的写入器模拟 SMB 降级。
- 目录加载自动运行与 5000 上限。
- 智能文件夹真实目录查询与未索引提示。

### UI / 真机

- 标签管理窄/宽、列表/详情、新建/合并/删除。
- 规则编辑、预览、自动运行提示、历史撤销与冲突 sheet。
- 智能文件夹新建/保存/打开/空态/未索引。
- 浅色 + 深色截图；AX 可操作；键盘可达。
- 全量回归维持当前基线（648/650，2 条既有失败）。

### 验收对照

| 验收项 | 证据 |
|---|---|
| xattr 读写 | 临时文件往返单测 + 真机 Finder 可见 |
| 外部改名 | FSEvents 改名提示真机截图 |
| SMB 降级 | 注入失败单测 + 真机提示截图 |
| 规则可撤销 | 运行记录撤销/冲突单测 + 真机 |
| 智能文件夹 | `.savedSearch` 互操作 + Spotlight 结果截图 |
| 固定 7 色 | 色板/索引单测 + 浅深色截图 |

## 10. 代码落点（计划）

新增：

- `Model/TagService.swift`、`TagLibraryStore.swift`、`TagRule.swift`、`TagRuleEngine.swift`、`TagRunLog.swift`、`SessionTagOverlay.swift`、`SmartFolder.swift`
- `UI/FFTagManagerPage.swift`、`FFTagRuleEditorSheet.swift`、`FFTagRulesSummaryView.swift`、`FFSmartFolderEditorSheet.swift`

修改：

- `Model/Tag.swift`（颜色枚举）、`Model/TagIndexStore.swift`（库/索引迁移）、`Bridge/TagBridge.swift`（索引修正 + 原生单源）、`UI/FFTagColorPalette.swift`（7 色）、`UI/SidebarView.swift`（智能文件夹区 + 管理入口）、`UI/SettingsWindowController.swift`（标签组入口）、`UI/MainWindowController+ToolTabs.swift`（标签管理标签）、`UI/MainWindowController.swift`（FSEvents 扩展）、列表/详情标签渲染。

## 11. 实施分期（同一 B3，按顺序提交）

1. **地基**：TagColor 枚举与索引修正、TagLibraryStore、原生 xattr 单源、旧数据迁移、7 色 UI 接入。
2. **标签管理页**：工具标签页、列表/详情、新建/合并/删除、全库计数。
3. **规则**：规则模型/引擎、编辑 sheet、预览、自动运行、运行记录与撤销、全部规则汇总。
4. **同步**：FSEvents 外部改名提示、文件移动索引迁移、SMB 会话覆盖层与提示。
5. **智能文件夹**：`.savedSearch` 读写、侧栏区块、从搜索保存、NSMetadataQuery 结果页。
6. **收口**：浅/深色走查、AX、全量回归、台账/仪表盘/HANDOVER、`make build` 部署。

## 12. 风险

- 颜色索引修正会让 Finder 侧已显示的颜色在 App 首次触碰后变化；以「库内预期颜色」为准，需在迁移说明中告知。
- 外部改名检测依赖已浏览目录范围；未浏览范围不做全盘推断。
- 智能文件夹依赖 Spotlight；未索引卷明确不可用，不做遍历回退。
- 规则自动运行在超大目录跳过并提示，避免卡顿。
