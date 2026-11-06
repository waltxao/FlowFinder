# 基线复跑 Runbook（FlowFinder）

> 本文件里的数字只解释口径，不是当前基线。每一步都以当轮输出为准；先执行 `shared_state_guard.sh snapshot`。

## 0. 前置

```bash
REPO="/Volumes/Iris-Data/文件管理系统/flowfinder-native"
cd "$REPO"
git status --short | wc -l
git stash list
git log -1 --format='%h %ad %s' --date=short
```

记录：

- 当前 HEAD、分支、未提交条数、untracked 条数、stash。
- 桌面副本版本 / 构建号 / 路径 / 是否运行；不要启动它。
- 仓库实际 `INFOPLIST_FILE`：从 `project.pbxproj` 读取，不猜路径。
- `/tmp` 是否已有其他会话的镜像或 derivedData 持有者。

`Makefile` 的 `swift-test` 含 `pkill -f "MacOS/FlowFinder"`，会结束用户实例；本流程**不使用** `make swift-test`。

## 1. 建 /tmp 镜像

```bash
MIRROR=$(mktemp -d /tmp/flowfinder-mirror.XXXXXX)
rsync -a \
  --exclude '.git' \
  --exclude 'rust-core/target' \
  --exclude 'build' \
  --exclude 'docs/images' \
  "$REPO/" "$MIRROR/"
```

镜像必须包含当前未提交改动，不要从 `git archive` 或上一次镜像复制。

## 2. 真隔离：同时改 pbxproj 与 Info.plist

```bash
MIRROR_ID="com.flowfinder.native.verify.$(date +%s).$$"
PBX="$MIRROR/FlowFinder/FlowFinder.xcodeproj/project.pbxproj"
PLIST="$MIRROR/FlowFinder/FlowFinder/Resources/Info.plist"

test -f "$PBX"
test -f "$PLIST"

# 只替换 App target 的精确字面量；.tests 带后缀，不会命中
sed -i '' \
  "s/PRODUCT_BUNDLE_IDENTIFIER = com\.flowfinder\.native;/PRODUCT_BUNDLE_IDENTIFIER = $MIRROR_ID;/g" \
  "$PBX"

plutil -replace CFBundleIdentifier -string "$MIRROR_ID" "$PLIST"

grep -n 'PRODUCT_BUNDLE_IDENTIFIER' "$PBX"
grep -n 'com.flowfinder.native.tests' "$PBX"   # 必须仍保留
```

只改 pbxproj 是假隔离：`Resources/Info.plist` 里的字面量会覆盖构建设置。构建后必须读产物：

```bash
DERIVED=$(mktemp -d /tmp/flowfinder-derived.XXXXXX)
xcodebuild build-for-testing \
  -project "$MIRROR/FlowFinder/FlowFinder.xcodeproj" \
  -scheme FlowFinderTests \
  -destination 'platform=macOS' \
  -derivedDataPath "$DERIVED" \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO

APP="$DERIVED/Build/Products/Debug/FlowFinder.app"
ACTUAL_ID=$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist")
codesign -dv --verbose=4 "$APP" 2>&1 | grep 'Identifier='

echo "MIRROR_ID=$MIRROR_ID"
echo "ACTUAL_ID=$ACTUAL_ID"
test "$ACTUAL_ID" = "$MIRROR_ID" || { echo "假隔离：产物 ID 不是镜像 ID" >&2; exit 1; }
test "$ACTUAL_ID" != "com.flowfinder.native" || { echo "假隔离：产物仍是基础 ID" >&2; exit 1; }
```

判定顺序与三层隔离细则见 `macos-bundle-id-isolation-verification`。产物 ID 不对就停止，不要启动测试宿主。

## 3. Rust

```bash
OUT=$(mktemp -d /tmp/flowfinder-audit.XXXXXX)
mkdir -p "$OUT/baseline" "$OUT/logs"

(cd "$MIRROR/rust-core" && cargo test 2>&1 | tee "$OUT/baseline/rust-test.log")
grep -E 'test result: (ok|FAILED)' "$OUT/baseline/rust-test.log" | tail -1
```

记录 passed / failed / 耗时；不要复用旧数字。

## 4. Swift XCTest：5 类一批

先发现测试类并检查列表：

```bash
CLASSES=$(grep -rhoE '(final )?class [A-Za-z0-9_]+: XCTestCase' \
  "$MIRROR/FlowFinder/Tests/FlowFinderTests" \
  | sed -E 's/.*class ([A-Za-z0-9_]+):.*/\1/' | sort -u)
printf '%s\n' "$CLASSES" | nl
printf '%s\n' "$CLASSES" | wc -l
```

当前基线的分组是**按类名字母序、每 5 类一批**；类数变化时批数随之变化，不要把 17 写死。发现不可运行的基类 / 辅助类时，从列表剔除并记录原因。

```bash
BATCH=0
ARGS=()
SUMMARY="$OUT/baseline/xctest-summary.txt"
: > "$SUMMARY"

run_batch() {
  BATCH=$((BATCH + 1))
  local log
  log=$(printf '%s/baseline/batch-%02d.log' "$OUT" "$BATCH")

  if xcodebuild test \
    -project "$MIRROR/FlowFinder/FlowFinder.xcodeproj" \
    -scheme FlowFinderTests \
    -destination 'platform=macOS' \
    -derivedDataPath "$DERIVED" \
    CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO \
    "${ARGS[@]}" 2>&1 | tee "$log"; then
    status=0
  else
    status=$?
  fi

  executed=$(grep -Eo 'Executed [0-9]+ tests?, with [0-9]+ failures?' "$log" | tail -1)
  if grep -q 'TEST SUCCEEDED' "$log"; then verdict=OK; else verdict=FAILED; fi
  printf 'BATCH %d status=%d %s verdict=%s :: %s\n' \
    "$BATCH" "$status" "${executed:-no-executed-line}" "$verdict" \
    "$(printf '%s ' "${ARGS[@]}")" >> "$SUMMARY"

  if [ "$status" -ne 0 ]; then
    # 失败批次逐类单跑，保留原批日志与单跑日志；不得直接写“净 0”
    for arg in "${ARGS[@]}"; do
      cls=${arg##*/}
      xcodebuild test \
        -project "$MIRROR/FlowFinder/FlowFinder.xcodeproj" \
        -scheme FlowFinderTests \
        -destination 'platform=macOS' \
        -derivedDataPath "$DERIVED" \
        CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO \
        "-only-testing:FlowFinderTests/$cls" \
        2>&1 | tee "$OUT/baseline/batch-$(printf '%02d' "$BATCH")-rerun-${cls}.log" || true
    done
  fi
  ARGS=()
}

i=0
while IFS= read -r class; do
  [ -n "$class" ] || continue
  ARGS+=("-only-testing:FlowFinderTests/$class")
  i=$((i + 1))
  if [ $((i % 5)) -eq 0 ]; then run_batch; fi
done <<< "$CLASSES"
if [ "${#ARGS[@]}" -gt 0 ]; then run_batch; fi

cat "$SUMMARY"
```

已知环境型测试（2026-10-23 核实）：

- `PaneStateDeleteFilterTests/testDeleteIsNonBlocking`：测试宿主把真实文件移到废纸篓时可能超时。
- `DuplicateScanBrowseRegressionTests`：分批 / 全串跑时受 sheet、TCC 与废纸篓服务影响；单跑可能通过。

处理规则：

- 单批失败不等于产品失败；先看失败类、单跑是否通过、失败是否为异步等待 / 废纸篓 / TCC。
- 单跑通过也要在报告里写「拼接」：失败批次、单跑日志、单跑耗时。只引用最终 summary 不能写「净 0」。
- 单跑仍失败、或失败断言涉及产品行为，记产品失败，不按环境失败放过。

## 5. FF_SELFTEST

```bash
SELFTEST_BIN="$APP/Contents/MacOS/FlowFinder"
rm -f /tmp/ff-debug.log

FF_SKIP_PERMISSION_GATE=1 FF_SELFTEST=1 "$SELFTEST_BIN" \
  > "$OUT/baseline/selftest.stdout" 2>&1 &
SELFTEST_PID=$!

for _ in $(seq 1 180); do
  grep -q '布局压力自检' /tmp/ff-debug.log 2>/dev/null && break
  kill -0 "$SELFTEST_PID" 2>/dev/null || break
  sleep 1
done

kill "$SELFTEST_PID" 2>/dev/null || true
wait "$SELFTEST_PID" 2>/dev/null || true
cp /tmp/ff-debug.log "$OUT/baseline/selftest.log" 2>/dev/null || true
```

读取：

```bash
grep -E '\[SELFTEST\]|布局压力自检' "$OUT/baseline/selftest.log" | tail -40
grep -c 'FAIL' "$OUT/baseline/selftest.log" || true
```

口径：

- 7 类汇总（POLICY / WELD / SHELL / WIDTH / REGION / AVOID / BEHAVIOR）合计通过数 + 失败数。
- `[SELFTEST] ①…⑩` 是 10 条独立落点 PASS 行，不在 7 类汇总里；所以 163 = 153 + 10 是口径差，不是冲突。
- `[STATE-OVERLAY] mode=error` 是覆盖层状态，不等于断言失败；以 `FAIL` 计数、7 类汇总、`布局压力自检 20轮 失败0` 为准。
- 自检宿主窗口未创建时，记「环境未验」，不要写成产品失败或通过。

## 6. 证据布局

```text
/tmp/flowfinder-audit.<timestamp>/
├── baseline/
│   ├── rust-test.log
│   ├── batch-01.log ... batch-NN.log
│   ├── batch-NN-rerun-<Class>.log
│   ├── xctest-summary.txt
│   ├── selftest.log
│   └── selftest.stdout
├── screenshots/
├── logs/
└── summary.txt
```

只有用户明确要求写文档时，才把需要长期保留的证据复制到 `docs/images/audit-<date>-<topic>/`；`/tmp` 原件保留到本轮收尾核对完成。

## 7. 失败模型

| 现象 | 先查 | 处理 |
|---|---|---|
| 测试宿主秒退 / `test runner hung` | 产物 `CFBundleIdentifier` 是否仍等于桌面副本 | 假隔离；停止测试，先修镜像 Info.plist 并重建 |
| 17 批中某批 `TEST-FAILURES` | 失败类、单跑日志、失败断言 | 单跑通过写「拼接」；仍失败记产品失败 |
| BATCH 1 超时 | 废纸篓服务 / 异步等待 | 单类单跑并记录；不直接判产品缺陷 |
| 自检没有汇总行 | 宿主窗口是否创建、日志路径 | 记环境未验；不要手算 |
| Rust 测试被旧产物污染 | 是否在镜像内执行 | 回到镜像 `rust-core` 重跑 |
| 测试总数与文档差 1–N | 当前源码是否新增/删除测试 | 以当轮 `Executed` 合计为准，更新报告 |
