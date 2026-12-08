//! Search engine for file discovery with filtering and fuzzy matching.
//!
//! Provides two main entry points:
//! - [`search_files`] — simple text search across file names
//! - [`search_with_filters`] — advanced search with file type, size, and date filters

use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};

use jwalk::WalkDir;
use nucleo_matcher::pattern::{CaseMatching, Normalization, Pattern};
use nucleo_matcher::{Config, Matcher, Utf32Str};

/// 文件名模糊打分器（Helix 同款 Smith-Waterman 匹配器）。
///
/// 换掉原来「字符按顺序出现即命中」的朴素实现：那个实现只能回答真假，
/// 无法区分「前缀命中」与「散落在中间」——搜索面板里输入 abc，
/// a-b-c-whatever.txt 会和 abc.txt 排在一起，用户看到的顺序毫无意义。
pub struct FuzzyScorer {
    matcher: Matcher,
    matcher_paths: Matcher,
    hay: Vec<char>,
    needle: Vec<char>,
    hay_paths: Vec<char>,
}

impl Default for FuzzyScorer {
    fn default() -> Self {
        Self::new()
    }
}

impl FuzzyScorer {
    pub fn new() -> Self {
        Self {
            matcher: Matcher::new(Config::DEFAULT),
            matcher_paths: Matcher::new(Config::DEFAULT.match_paths()),
            hay: Vec::new(),
            needle: Vec::new(),
            hay_paths: Vec::new(),
        }
    }

    /// 命中则返回匹配得分（越大越靠前）；未命中返回 None。
    ///
    /// 空查询一律命中、得分 0：搜索面板空关键词时按遍历顺序列出，
    /// 与旧的 fuzzy_match 语义保持一致。
    pub fn score(&mut self, haystack: &str, needle: &str) -> Option<u16> {
        if needle.is_empty() {
            return Some(0);
        }
        let hay = Utf32Str::new(haystack, &mut self.hay);
        let ndl = Utf32Str::new(needle, &mut self.needle);
        self.matcher.fuzzy_match(hay, ndl)
    }

    /// 整条路径打分（路径分隔符算词边界，src/ffi/mod.rs 这类目标更容易冒头）。
    pub fn score_path(&mut self, path: &str, needle: &str) -> Option<u16> {
        if needle.is_empty() {
            return Some(0);
        }
        let hay = Utf32Str::new(path, &mut self.hay_paths);
        let ndl = Utf32Str::new(needle, &mut self.needle);
        self.matcher_paths.fuzzy_match(hay, ndl)
    }
}

/// 把用户输入解析成多词 Pattern（支持 ^ 前缀锚定、! 排除等语法）。
pub fn fuzzy_pattern(needle: &str) -> Pattern {
    Pattern::parse(needle, CaseMatching::Ignore, Normalization::Smart)
}

/// 多词查询打分：空格分词的每一项都必须命中（AND 语义），得分累加。
pub fn pattern_score(pattern: &Pattern, haystack: &str, matcher: &mut Matcher) -> Option<u32> {
    let mut buf: Vec<char> = Vec::new();
    pattern.score(Utf32Str::new(haystack, &mut buf), matcher)
}

/// 保留旧签名：真假判定 = 得分存在。
///
/// 有 FuzzyScorer 之后应优先用得分做排序；这个函数只服务于只需要
/// 「能不能命中」的调用点，以及既有单测。
pub fn fuzzy_match(haystack: &str, needle: &str) -> bool {
    FuzzyScorer::new().score(haystack, needle).is_some()
}

/// Execution limits and cooperative-cancellation configuration for a search.
#[derive(Debug, Clone)]
pub struct SearchConfig {
    /// Stop after delivering this many results. `0` means unlimited.
    pub max_results: usize,
    /// Maximum directory recursion depth (`None` = unlimited). A depth of
    /// `1` visits only the root's immediate children.
    pub max_depth: Option<usize>,
}

impl Default for SearchConfig {
    fn default() -> Self {
        Self {
            max_results: 500,
            max_depth: None,
        }
    }
}

/// Filter criteria for advanced file search.
#[derive(Debug, Clone, Default)]
pub struct SearchFilters {
    /// Comma-separated file extensions (e.g., "jpg,png,gif").
    pub file_types: Option<String>,
    /// Minimum file size in bytes.
    pub min_size: Option<u64>,
    /// Maximum file size in bytes.
    pub max_size: Option<u64>,
    /// Modified after this UNIX timestamp.
    pub modified_after: Option<i64>,
    /// Modified before this UNIX timestamp.
    pub modified_before: Option<i64>,
}

/// A single search result entry.
#[derive(Debug, Clone)]
pub struct SearchResult {
    pub path: String,
    pub name: String,
    pub size: u64,
    pub modified: i64,
    pub is_dir: bool,
}


/// Search for files matching `query` under `root_path`.
///
/// Results are delivered through the callback as they are found. The walk
/// polls `cancel_token` at every entry and stops early when it is set; it
/// also stops after `config.max_results` results and never descends deeper
/// than `config.max_depth`.
// P2-17 修复：改为回调消费结果模式，不返回 Vec，避免双重克隆。
pub fn search_files<F>(
    root_path: &str,
    query: &str,
    config: &SearchConfig,
    cancel_token: &AtomicBool,
    callback: &mut F,
) -> Result<(), std::io::Error>
where
    F: FnMut(SearchResult),
{
    let mut walker = WalkDir::new(root_path).skip_hidden(false);
    if let Some(depth) = config.max_depth {
        walker = walker.max_depth(depth);
    }

    let mut scorer = FuzzyScorer::new();
    let capped = config.max_results != 0;
    let mut ranked: Vec<(u16, SearchResult)> = Vec::new();
    let mut delivered = 0usize;

    for entry in walker.into_iter().filter_map(|e| e.ok()) {
        if cancel_token.load(Ordering::Relaxed) {
            break;
        }
        let name = entry.file_name().to_string_lossy().to_string();
        // 打分而不是布尔命中：拿不到得分即不匹配；空查询恒 0 分全收。
        let Some(score) = scorer.score(&name, query) else {
            continue;
        };
        if capped && delivered + ranked.len() >= config.max_results {
            break;
        }
        let meta = entry.metadata().ok();
        let modified = meta
            .as_ref()
            .and_then(|m| m.modified().ok())
            .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
            .map(|d| d.as_secs() as i64)
            .unwrap_or(0);
        let size = meta.as_ref().map(|m| m.len()).unwrap_or(0);
        let is_dir = entry.file_type().is_dir();
        let path = entry.path().to_string_lossy().to_string();

        let result = SearchResult {
            path,
            name,
            size,
            modified,
            is_dir,
        };
        if capped {
            // 上限已知 = 结果集有界 = 可以安全地缓冲后按得分重排。
            ranked.push((score, result));
        } else {
            // 无上限 = 结果可能极多，保持流式交付（不缓冲、不打乱即时性）。
            callback(result);
            delivered += 1;
        }
    }

    if capped {
        deliver_ranked(ranked, config.max_results, cancel_token, callback);
    }

    Ok(())
}

/// 按得分从高到低交付缓冲结果（同分保持遍历顺序：`sort_by` 是稳定排序）。
///
/// 只在 `max_results` 有上限时使用：上限意味着结果集有界，可以安全地
/// 先收集再重排；无上限时仍然是流式交付，避免把大目录的命中全塞进内存。
fn deliver_ranked<F>(
    mut ranked: Vec<(u16, SearchResult)>,
    max_results: usize,
    cancel_token: &AtomicBool,
    callback: &mut F,
) where
    F: FnMut(SearchResult),
{
    ranked.sort_by(|a, b| b.0.cmp(&a.0));
    let mut delivered = 0usize;
    for (_, result) in ranked {
        if cancel_token.load(Ordering::Relaxed) {
            return;
        }
        if max_results != 0 && delivered >= max_results {
            break;
        }
        callback(result);
        delivered += 1;
    }
}

/// Search for files with advanced filters.
///
/// Results are delivered through the callback as they are found. The walk
/// polls `cancel_token` at every entry and stops early when it is set; it
/// also stops after `config.max_results` results and never descends deeper
/// than `config.max_depth`.
// P2-17 修复：改为回调消费结果模式，不返回 Vec，避免双重克隆。
pub fn search_with_filters<F>(
    root_path: &str,
    query: &str,
    filters: &SearchFilters,
    config: &SearchConfig,
    cancel_token: &AtomicBool,
    callback: &mut F,
) -> Result<(), std::io::Error>
where
    F: FnMut(SearchResult),
{
    // Parse file type filter
    let allowed_extensions: Option<Vec<String>> = filters.file_types.as_ref().map(|types| {
        types
            .split(',')
            .map(|s| s.trim().to_lowercase())
            .collect()
    });

    let mut walker = WalkDir::new(root_path).skip_hidden(false);
    if let Some(depth) = config.max_depth {
        walker = walker.max_depth(depth);
    }

    let mut scorer = FuzzyScorer::new();
    let mut delivered = 0usize;
    for entry in walker.into_iter().filter_map(|e| e.ok()) {
        if cancel_token.load(Ordering::Relaxed) {
            return Ok(());
        }
        if config.max_results != 0 && delivered >= config.max_results {
            break;
        }
        let name = entry.file_name().to_string_lossy().to_string();

        // Name filter（nucleo 模糊打分：拿不到得分即不匹配）
        if !query.is_empty() && scorer.score(&name, query).is_none() {
            continue;
        }

        let meta = entry.metadata().ok();
        let modified = meta
            .as_ref()
            .and_then(|m| m.modified().ok())
            .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
            .map(|d| d.as_secs() as i64)
            .unwrap_or(0);
        let size = meta.as_ref().map(|m| m.len()).unwrap_or(0);
        let is_dir = entry.file_type().is_dir();
        let path = entry.path().to_string_lossy().to_string();

        // File type filter
        if let Some(ref extensions) = allowed_extensions {
            let ext = Path::new(&name)
                .extension()
                .map(|e| e.to_string_lossy().to_string())
                .unwrap_or_default();
            if !extensions.contains(&ext) {
                continue;
            }
        }

        // Size filter
        if let Some(min) = filters.min_size {
            if size < min {
                continue;
            }
        }
        if let Some(max) = filters.max_size {
            if size > max {
                continue;
            }
        }

        // Date filter
        if let Some(after) = filters.modified_after {
            if modified < after {
                continue;
            }
        }
        if let Some(before) = filters.modified_before {
            if modified > before {
                continue;
            }
        }

        let result = SearchResult {
            path,
            name,
            size,
            modified,
            is_dir,
        };
        // 回调直接消费 result，无需克隆
        callback(result);
        delivered += 1;
    }

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_fuzzy_match_basic() {
        assert!(fuzzy_match("hello world", "hw"));
        assert!(fuzzy_match("hello world", "hello"));
        assert!(fuzzy_match("Document.pdf", "doc"));
        assert!(!fuzzy_match("hello world", "xyz"));
        assert!(fuzzy_match("TestFile.txt", "tf"));
    }

    #[test]
    fn test_fuzzy_match_case_insensitive() {
        assert!(fuzzy_match("HelloWorld", "hw"));
        assert!(fuzzy_match("UPPERCASE", "upper"));
        assert!(fuzzy_match("MixedCase", "mixed"));
    }

    #[test]
    fn test_fuzzy_match_empty() {
        assert!(fuzzy_match("anything", ""));
    }

    #[test]
    fn test_search_files_empty_dir() {
        let tmp = std::env::temp_dir();
        let mut results: Vec<SearchResult> = Vec::new();
        let cancel = AtomicBool::new(false);
        let _ = search_files(
            &tmp.to_string_lossy(),
            "nonexistent_file_xyz_123",
            &SearchConfig::default(),
            &cancel,
            &mut |r| results.push(r),
        );
        // Should return empty results for non-matching query
        assert!(results.is_empty());
    }

    #[test]
    fn test_search_with_filters_size() {
        let tmp = tempfile::TempDir::new().unwrap();
        let file_path = tmp.path().join("test.txt");
        std::fs::write(&file_path, "hello world").unwrap();

        let filters = SearchFilters {
            file_types: None,
            min_size: Some(5),
            max_size: Some(20),
            modified_after: None,
            modified_before: None,
        };

        let mut results: Vec<SearchResult> = Vec::new();
        let cancel = AtomicBool::new(false);
        let _ = search_with_filters(
            &tmp.path().to_string_lossy(),
            "test",
            &filters,
            &SearchConfig::default(),
            &cancel,
            &mut |r| results.push(r),
        );

        assert!(!results.is_empty(), "Should find test.txt with size filter");
    }

    #[test]
    fn test_search_with_filters_file_type() {
        let tmp = tempfile::TempDir::new().unwrap();
        std::fs::write(tmp.path().join("test.txt"), "hello").unwrap();
        std::fs::write(tmp.path().join("image.jpg"), "fake image").unwrap();

        let filters = SearchFilters {
            file_types: Some("txt".to_string()),
            min_size: None,
            max_size: None,
            modified_after: None,
            modified_before: None,
        };

        let mut results: Vec<SearchResult> = Vec::new();
        let cancel = AtomicBool::new(false);
        let _ = search_with_filters(
            &tmp.path().to_string_lossy(),
            "",
            &filters,
            &SearchConfig::default(),
            &cancel,
            &mut |r| results.push(r),
        );

        assert_eq!(results.len(), 1, "Should find only .txt file");
        assert!(results[0].name.ends_with(".txt"));
    }

    #[test]
    fn test_search_max_results_boundary() {
        let tmp = tempfile::TempDir::new().unwrap();
        for i in 0..10 {
            std::fs::write(tmp.path().join(format!("data_{}.txt", i)), "x").unwrap();
        }
        let cancel = AtomicBool::new(false);

        // Cap of 3 → exactly 3 results, even though 10 match.
        let capped = SearchConfig {
            max_results: 3,
            max_depth: None,
        };
        let mut results: Vec<SearchResult> = Vec::new();
        let _ = search_files(
            &tmp.path().to_string_lossy(),
            "data",
            &capped,
            &cancel,
            &mut |r| results.push(r),
        );
        assert_eq!(results.len(), 3, "max_results cap must be respected");

        // max_results = 0 → unlimited.
        let unlimited = SearchConfig {
            max_results: 0,
            max_depth: None,
        };
        let mut all: Vec<SearchResult> = Vec::new();
        let _ = search_files(
            &tmp.path().to_string_lossy(),
            "data",
            &unlimited,
            &cancel,
            &mut |r| all.push(r),
        );
        assert_eq!(all.len(), 10, "max_results=0 must not cap results");
    }

    #[test]
    fn test_search_max_depth() {
        let tmp = tempfile::TempDir::new().unwrap();
        let deep = tmp.path().join("sub").join("deep");
        std::fs::create_dir_all(&deep).unwrap();
        std::fs::write(tmp.path().join("top.txt"), "x").unwrap();
        std::fs::write(tmp.path().join("sub").join("mid.txt"), "x").unwrap();
        std::fs::write(deep.join("deep.txt"), "x").unwrap();

        let config = SearchConfig {
            max_results: 0,
            max_depth: Some(1),
        };
        let cancel = AtomicBool::new(false);
        let mut results: Vec<SearchResult> = Vec::new();
        let _ = search_with_filters(
            &tmp.path().to_string_lossy(),
            "",
            &SearchFilters::default(),
            &config,
            &cancel,
            &mut |r| results.push(r),
        );

        assert!(
            results.iter().any(|r| r.name == "top.txt"),
            "depth-1 search must include the root's direct children"
        );
        assert!(
            !results.iter().any(|r| r.name == "mid.txt"),
            "depth-1 search must not descend into sub/"
        );
        assert!(
            !results.iter().any(|r| r.name == "deep.txt"),
            "depth-1 search must not reach depth 2"
        );
    }

    #[test]
    fn test_search_cancel_mid_walk() {
        use std::sync::atomic::{AtomicBool as AB, AtomicUsize, Ordering as Ord};
        use std::sync::Arc;
        use std::time::{Duration, Instant};

        // A large flat directory so the walk outlasts the cancel request.
        let tmp = tempfile::TempDir::new().unwrap();
        let total = 8000;
        for i in 0..total {
            std::fs::write(tmp.path().join(format!("file_{:05}.txt", i)), "x").unwrap();
        }

        let cancel = Arc::new(AB::new(false));
        let cancel_in_thread = Arc::clone(&cancel);
        let count = Arc::new(AtomicUsize::new(0));
        let count_in_thread = Arc::clone(&count);
        let first_result = Arc::new(AB::new(false));
        let first_in_thread = Arc::clone(&first_result);

        let config = SearchConfig {
            max_results: 0,
            max_depth: None,
        };
        let filters = SearchFilters::default();

        let handle = std::thread::spawn(move || {
            let _ = search_with_filters(
                &tmp.path().to_string_lossy(),
                "",
                &filters,
                &config,
                &cancel_in_thread,
                &mut |_| {
                    count_in_thread.fetch_add(1, Ord::Relaxed);
                    first_in_thread.store(true, Ord::Relaxed);
                },
            );
        });

        // Wait for the walk to start delivering results, then cancel mid-walk.
        let deadline = Instant::now() + Duration::from_secs(30);
        while !first_result.load(Ord::Relaxed) && Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(5));
        }
        assert!(first_result.load(Ord::Relaxed), "walk should have started");
        cancel.store(true, Ord::Relaxed);

        handle.join().unwrap();

        let delivered = count.load(Ord::Relaxed);
        assert!(
            delivered < total,
            "cancelled walk must stop early: delivered {} of {}",
            delivered,
            total
        );
        // Callbacks are synchronous: once the search returns, no more can
        // arrive, so the count is stable.
        assert_eq!(delivered, count.load(Ord::Relaxed), "no late callbacks");
    }

    #[test]
    fn test_search_pre_cancelled_emits_nothing() {
        let tmp = tempfile::TempDir::new().unwrap();
        for i in 0..20 {
            std::fs::write(tmp.path().join(format!("file_{}.txt", i)), "x").unwrap();
        }

        let cancel = AtomicBool::new(true);
        let mut results: Vec<SearchResult> = Vec::new();
        let _ = search_files(
            &tmp.path().to_string_lossy(),
            "",
            &SearchConfig::default(),
            &cancel,
            &mut |r| results.push(r),
        );
        assert!(results.is_empty(), "pre-cancelled search must emit nothing");
    }

    // MARK: - G09：nucleo 打分排序 + jwalk 并行一致性

    #[test]
    fn test_fuzzy_score_ranks_prefix_match_above_scattered_match() {
        let mut scorer = FuzzyScorer::new();
        let prefix = scorer.score("abc_report.txt", "abc").expect("前缀必须命中");
        let scattered = scorer
            .score("a-b-c-whatever.txt", "abc")
            .expect("散落命中仍然算命中");
        assert!(
            prefix > scattered,
            "连续前缀的得分必须高于被分隔符打散的命中：prefix={} scattered={}",
            prefix,
            scattered
        );
    }

    #[test]
    fn test_fuzzy_score_orders_results_under_max_results_cap() {
        let tmp = tempfile::TempDir::new().unwrap();
        // 目标文件按字母精确开头，干扰项把同样三个字符打散到名字各处。
        std::fs::write(tmp.path().join("abc.txt"), "x").unwrap();
        std::fs::write(tmp.path().join("a-b-c-noise.txt"), "x").unwrap();

        let config = SearchConfig {
            max_results: 10,
            max_depth: None,
        };
        let cancel = AtomicBool::new(false);
        let mut results: Vec<SearchResult> = Vec::new();
        search_files(
            &tmp.path().to_string_lossy(),
            "abc",
            &config,
            &cancel,
            &mut |r| results.push(r),
        )
        .unwrap();

        assert_eq!(results.len(), 2, "两个都该命中");
        assert_eq!(
            results[0].name, "abc.txt",
            "有上限时应按得分交付，精确开头排第一（实际顺序：{:?}）",
            results.iter().map(|r| r.name.as_str()).collect::<Vec<_>>()
        );
    }

    #[test]
    fn test_pattern_score_requires_every_word() {
        let pattern = fuzzy_pattern("ffi mod");
        let mut matcher = Matcher::new(Config::DEFAULT.match_paths());
        assert!(
            pattern_score(&pattern, "src/ffi/mod.rs", &mut matcher).is_some(),
            "两个词都出现时必须命中"
        );
        assert!(
            pattern_score(&pattern, "src/ffi/main.rs", &mut matcher).is_none(),
            "缺任一词必须不命中（AND 语义）"
        );
    }

    /// 并行遍历与串行遍历必须交出同一批结果——jwalk 的 rayon 并行只允许
    /// 改变顺序，不允许丢条目或多条目。
    #[test]
    fn test_parallel_walk_matches_serial_walk_result_set() {
        use jwalk::Parallelism;

        let tmp = tempfile::TempDir::new().unwrap();
        for d in 0..4 {
            let dir = tmp.path().join(format!("dir_{}", d));
            std::fs::create_dir_all(&dir).unwrap();
            for i in 0..25 {
                std::fs::write(dir.join(format!("item_{}_{}.txt", d, i)), "x").unwrap();
            }
        }
        let root = tmp.path().to_string_lossy().to_string();

        let collect = |parallelism: Parallelism| -> Vec<String> {
            let mut names: Vec<String> = jwalk::WalkDir::new(&root)
                .skip_hidden(false)
                .parallelism(parallelism)
                .into_iter()
                .filter_map(|e| e.ok())
                .filter(|e| e.file_type().is_file())
                .map(|e| e.path().to_string_lossy().to_string())
                .collect();
            names.sort();
            names
        };

        let serial = collect(Parallelism::Serial);
        let parallel = collect(Parallelism::RayonDefaultPool {
            busy_timeout: std::time::Duration::from_secs(5),
        });
        assert_eq!(serial.len(), 100, "4×25 个文件一个都不能少");
        assert_eq!(serial, parallel, "并行遍历不得改变结果集");
    }
}