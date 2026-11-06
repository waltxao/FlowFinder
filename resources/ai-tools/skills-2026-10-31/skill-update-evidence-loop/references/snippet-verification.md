# 片段验证

适用于 `references/` 里有 HTML/JS 骨架或脚本的 Skill。目标不是“看起来对”，而是坏页必败、好页必过、真实骨架也过。

## 1. 静态检查

```bash
python3 scripts/verify_skill.py <skill-dir>
```

它检查 frontmatter、`name`、单行 `description`、fences、未完成标记、引用文件，抽取 `js` 与 `html` 代码块，跑 `node --check` 和 HTML 标签平衡。输出 `ok:false` 时先修静态错误。

静态检查只能证明语法和嵌套合法。它不会发现“展开态有两个图标”“药丸 54、圆钮 42”“标签压住手柄”这类问题；这些必须进浏览器。

## 2. 造 bad / good 两页

从骨架复制一个最小页。下面是 good 版；bad 版只改两处：

- `.circle` 的 `height` 改成 `42px`；
- 第一个 `.view` 里的 `thumb` 去掉 `style="display:none"`。

```html
<!doctype html>
<meta charset="utf-8">
<style>
  .view { position: relative; display: none; width: 420px; height: 200px; background: #eee; }
  .view.on { display: block; }
  .pill { position: relative; width: 180px; height: 54px; background: #fff; border-radius: 27px; }
  .circle { position: relative; display: inline-block; width: 54px; height: 54px; background: #fff; border-radius: 50%; }
  .preview { width: 60px; height: 60px; background: #bbb; }
  .thumb { display: inline-block; width: 20px; height: 20px; background: #999; }
</style>
<div id="cmp" data-active-model="a">
  <button type="button" data-model="a" aria-pressed="true">A</button>
  <button type="button" data-model="b" aria-pressed="false">B</button>
  <div class="view on" data-m="a">
    <div class="preview"></div><div class="pill"></div><div class="circle"></div>
    <div class="handle"><span class="thumb" style="display:none"></span></div>
  </div>
  <div class="view" data-m="b">
    <div class="preview"></div><div class="pill"></div><div class="circle"></div>
    <div class="handle"><span class="thumb" style="display:none"></span></div>
  </div>
</div>
<script>
  document.getElementById('cmp').addEventListener('click', (event) => {
    const button = event.target.closest('button[data-model]');
    if (!button) return;
    const root = document.getElementById('cmp');
    root.dataset.activeModel = button.dataset.model;
    root.querySelectorAll('button[data-model]').forEach((item) => {
      item.setAttribute('aria-pressed', String(item === button));
    });
    root.querySelectorAll('.view').forEach((view) => {
      view.classList.toggle('on', view.dataset.m === button.dataset.model);
    });
  });
</script>
```

## 3. 同一次执行的断言

用浏览器 MCP 打开 bad 页。`new_page` 返回 `pageId`，把它传给 `evaluate_script`。下面整段必须一次调用完成：点击、等重绘、读尺寸、抛错都在同一个函数里。

```js
async () => {
  const root = document.querySelector('[data-active-model]');
  if (!root) throw new Error('找不到根节点');
  const waitPaint = async () => {
    await new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve)));
    await new Promise((resolve) => setTimeout(resolve, 180));
  };
  const box = (element) => {
    const rect = element.getBoundingClientRect();
    return { w: Math.round(rect.width), h: Math.round(rect.height) };
  };
  const results = [];
  const buttons = [...root.querySelectorAll('button[data-model], button[data-seam]')];
  for (const button of buttons) {
    button.click();
    await waitPaint();
    const axis = button.dataset.model ? 'model' : 'seam';
    const key = 'active' + axis[0].toUpperCase() + axis.slice(1);
    const view = root.querySelector('.view[data-m="' + root.dataset[key] + '"]') || root;
    const pill = view.querySelector('.pill');
    const circles = [...view.querySelectorAll('.circle')];
    const thumb = view.querySelector('.handle .thumb');
    const preview = view.querySelector('.preview');
    const pillHeight = pill ? pill.getBoundingClientRect().height : null;
    results.push({
      control: button.textContent.trim(),
      axis,
      stateOk: root.dataset[key] === button.dataset[axis],
      pressedOk: button.getAttribute('aria-pressed') === 'true',
      container: box(view),
      notCollapsed: box(view).h > 0,
      // 这里把每个 view 当作展开态；折叠态请改成断言缩略图可见、大预览隐藏。
      singleAsset: !(preview && thumb && getComputedStyle(thumb).display !== 'none'),
      sameHeight: pillHeight && circles.length
        ? circles.every((circle) => Math.abs(circle.getBoundingClientRect().height - pillHeight) < 1)
        : null,
    });
  }
  const failed = results.filter((item) =>
    !item.stateOk || !item.pressedOk || !item.notCollapsed ||
    item.singleAsset === false || item.sameHeight === false
  );
  if (failed.length) throw new Error('存在未通过项：' + JSON.stringify(failed));
  return { checked: results.length, ok: true };
}
```

bad 页的预期失败必须点名具体字段，例如：

```text
Error: 存在未通过项：[{"control":"A","axis":"model","stateOk":true,"pressedOk":true,"container":{"w":420,"h":200},"notCollapsed":true,"singleAsset":false,"sameHeight":false},{"control":"B",...,"singleAsset":true,"sameHeight":false}]
```

good 页的预期输出：

```json
{"checked":2,"ok":true}
```

bad 页如果不失败，说明断言没覆盖规则或选择器没命中；先改断言，不要改结论。

## 4. 真实骨架也要测

从目标 Skill 的 `references/` 抽出真实 HTML 骨架，写到 `/tmp`，打开后跑几何断言。下面假定骨架根节点是 `#fix`、画框是 `.frame`；按实际骨架替换选择器。

```js
() => {
  const intersects = (a, b) => !(
    a.right <= b.left || b.right <= a.left || a.bottom <= b.top || b.bottom <= a.top
  );
  const root = document.querySelector('#fix');
  if (!root) throw new Error('找不到 #fix');
  const frame = root.querySelector('.frame');
  if (!frame) throw new Error('找不到 .frame');
  const frameRect = frame.getBoundingClientRect();
  const kids = [...frame.children].filter((el) => el.tagName === 'DIV').map((el) => {
    const rect = el.getBoundingClientRect();
    return {
      w: Math.round(rect.width),
      h: Math.round(rect.height),
      bottom: Math.round(rect.bottom - frameRect.top),
      right: Math.round(rect.right - frameRect.left),
      rect,
    };
  });
  if (!kids.length) throw new Error('.frame 没有子元素');
  const labels = [...root.querySelectorAll('p, span')].map((el) => ({
    text: el.textContent.trim(),
    rect: el.getBoundingClientRect(),
  }));
  const labelOverlaps = [];
  for (let i = 0; i < labels.length; i += 1) {
    for (let j = i + 1; j < labels.length; j += 1) {
      if (intersects(labels[i].rect, labels[j].rect)) {
        labelOverlaps.push([labels[i].text, labels[j].text]);
      }
    }
  }
  const captions = [...root.querySelectorAll('p')];
  const caption = captions[captions.length - 1];
  return {
    frame: { w: Math.round(frameRect.width), h: Math.round(frameRect.height) },
    kids: kids.map(({ rect, ...rest }) => rest),
    equalHeight: kids.every((kid) => kid.h === kids[0].h),
    equalBottom: kids.every((kid) => kid.bottom === kids[0].bottom),
    noOverflow: kids.every((kid) => kid.right <= Math.round(frameRect.width)),
    captionBelow: caption ? caption.getBoundingClientRect().top >= frameRect.bottom : null,
    labelOverlaps,
  };
}
```

判定：`frame.h > 0`、`equalHeight`、`equalBottom`、`noOverflow` 全 true，`captionBelow` 为 true，`labelOverlaps` 为空。任何一项失败就改骨架，然后重跑 bad、good、真实三层。

## 5. 截图与清理

- 截图放在断言之后；点击与截图分在不同调用时，截图可能是上一帧。
- `evaluate_script` 的返回值必须能 JSON 序列化；用 `throw new Error(...)` 表示失败。
- 关闭测试页，删除 `/tmp` 下的 mock 文件。
- 不要把浏览器截图当作唯一证据；以断言 JSON 为准，截图只作视觉佐证。
