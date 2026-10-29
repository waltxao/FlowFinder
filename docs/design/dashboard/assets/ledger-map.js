// 台账关键词 → 模块映射。仅用于 Node 抽取脚本；浏览器不加载此文件。
window.LEDGER_MAP = [
  { modules: ['dock'], keywords: ['底坞', '药丸', '卡片', 'Dock', 'dock', '动作条', '展开卡片'] },
  { modules: ['sidebar'], keywords: ['侧栏', '收藏', '设备行', '容量条', '位置分区'] },
  { modules: ['tabs'], keywords: ['标签条', '标签页', '标签合并', 'MRU', '双→单', '每栏独立'] },
  { modules: ['top-bar'], keywords: ['工具栏', '面包屑', '大标题', '标题区', 'hero', '顶部'] },
  { modules: ['list'], keywords: ['列表', '行高', '密度', '列宽', '列锁定', '三列', '两列'] },
  { modules: ['grid'], keywords: ['网格'] },
  { modules: ['settings'], keywords: ['设置'] },
  { modules: ['tag-manager'], keywords: ['标签管理', 'xattr', 'Finder 同步', '规则面板'] },
  { modules: ['duplicate'], keywords: ['查重', '重复文件'] },
  { modules: ['tasks'], keywords: ['任务中心', '任务进度'] },
  { modules: ['welcome-preview'], keywords: ['欢迎', '文件预览', '预览页'] },
  { modules: ['sheets'], keywords: ['Sheet', '批量重命名', '冲突'] },
  { modules: ['states'], keywords: ['空态', '加载态', '错误态', '权限', '五状态', 'TCC'] },
  { modules: ['icons'], keywords: ['图标', 'SF Symbol', 'Symbols'] },
  { modules: ['motion-tokens'], keywords: ['动效', '令牌', '圆角', '0.36s', '玻璃材质'] }
];
