//! 目录同步比对（对标 Path Finder FolderSync）。v0.8.1 Task 4.2。
//!
//! 职责边界：**只比对，不动文件**。写操作交给 `parallel_ops` / `file_ops`，
//! 这样 UI 侧可以先出「预演计划（Dry-Run Plan）」，用户确认后才执行。
//!
//! 默认快速模式比对 `size + mtime`；mtime 差异落在容差内且 size 相同则判 `Identical`
//! （不同文件系统的时间戳精度不同，2 秒容差可吸收 FAT/exFAT 的 2 秒粒度）。
//! 精确模式由调用方决定是否进一步算 BLAKE3，本模块不擅自读全文件。

use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::SystemTime;

/// 单个条目的同步状态。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SyncStatus {
    /// 只在左侧存在。
    LeftOnly,
    /// 只在右侧存在。
    RightOnly,
    /// 两侧都有，左侧更新。
    LeftNewer,
    /// 两侧都有，右侧更新。
    RightNewer,
    /// 两侧都有，但大小或类型不同（无法用时间判断谁新）。
    SizeOrTypeMismatch,
    /// 两侧一致。
    Identical,
}

impl SyncStatus {
    pub fn as_str(&self) -> &'static str {
        match self {
            SyncStatus::LeftOnly => "left_only",
            SyncStatus::RightOnly => "right_only",
            SyncStatus::LeftNewer => "left_newer",
            SyncStatus::RightNewer => "right_newer",
            SyncStatus::SizeOrTypeMismatch => "size_or_type_mismatch",
            SyncStatus::Identical => "identical",
        }
    }

    /// 该状态是否需要在同步时做点什么（Identical 不需要）。
    pub fn is_actionable(&self) -> bool {
        !matches!(self, SyncStatus::Identical)
    }
}

/// 一条比对结果。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SyncDiffEntry {
    /// 相对各自根目录的路径（两侧一致，用 `/` 分隔）。
    pub relative_path: String,
    pub status: SyncStatus,
    pub left_size: Option<u64>,
    pub right_size: Option<u64>,
    pub is_directory: bool,
}

/// mtime 容差（秒）：FAT/exFAT 只有 2 秒粒度，不同文件系统同时复制会差一两秒。
pub const MTIME_TOLERANCE_SECS: u64 = 2;

fn relative_path(root: &Path, full: &Path) -> String {
    full.strip_prefix(root)
        .map(|p| p.to_string_lossy().replace('\\', "/"))
        .unwrap_or_else(|_| full.to_string_lossy().replace('\\', "/"))
}

fn collect(root: &Path) -> Result<BTreeMap<String, (u64, u64, bool)>, String> {
    // 返回 path -> (size, mtime_secs, is_directory)；目录 size 记 0。
    if !root.is_dir() {
        return Err(format!("不是目录: {}", root.display()));
    }
    let mut out = BTreeMap::new();
    let mut stack: Vec<PathBuf> = vec![root.to_path_buf()];
    while let Some(dir) = stack.pop() {
        let entries = fs::read_dir(&dir).map_err(|e| format!("读取失败 {}: {}", dir.display(), e))?;
        for entry in entries {
            let entry = entry.map_err(|e| format!("读取条目失败: {}", e))?;
            let path = entry.path();
            let meta = entry.metadata().map_err(|e| format!("读取元数据失败 {}: {}", path.display(), e))?;
            let is_dir = meta.is_dir();
            let size = if is_dir { 0 } else { meta.len() };
            let mtime = meta
                .modified()
                .ok()
                .and_then(|t| t.duration_since(SystemTime::UNIX_EPOCH).ok())
                .map(|d| d.as_secs())
                .unwrap_or(0);
            out.insert(relative_path(root, &path), (size, mtime, is_dir));
            if is_dir {
                stack.push(path);
            }
        }
    }
    Ok(out)
}

/// 比对两个目录树，返回按路径排序的差异列表（含 Identical 项，便于 UI 显示总览）。
pub fn compare(left: &Path, right: &Path) -> Result<Vec<SyncDiffEntry>, String> {
    let l = collect(left)?;
    let r = collect(right)?;
    let mut keys: Vec<&String> = l.keys().chain(r.keys()).collect();
    keys.sort();
    keys.dedup();

    let mut out = Vec::with_capacity(keys.len());
    for key in keys {
        match (l.get(key), r.get(key)) {
            (Some(&(ls, lm, ld)), Some(&(rs, rm, rd))) => {
                let status = if ld != rd {
                    SyncStatus::SizeOrTypeMismatch
                } else if ld {
                    // 目录本身不参与新旧判断：内容差异由子项各自报。
                    SyncStatus::Identical
                } else if ls != rs {
                    SyncStatus::SizeOrTypeMismatch
                } else {
                    let diff = lm.abs_diff(rm);
                    if diff <= MTIME_TOLERANCE_SECS {
                        SyncStatus::Identical
                    } else if lm > rm {
                        SyncStatus::LeftNewer
                    } else {
                        SyncStatus::RightNewer
                    }
                };
                out.push(SyncDiffEntry {
                    relative_path: key.clone(),
                    status,
                    left_size: Some(ls),
                    right_size: Some(rs),
                    is_directory: ld,
                });
            }
            (Some(&(ls, _, ld)), None) => out.push(SyncDiffEntry {
                relative_path: key.clone(),
                status: SyncStatus::LeftOnly,
                left_size: Some(ls),
                right_size: None,
                is_directory: ld,
            }),
            (None, Some(&(rs, _, rd))) => out.push(SyncDiffEntry {
                relative_path: key.clone(),
                status: SyncStatus::RightOnly,
                left_size: None,
                right_size: Some(rs),
                is_directory: rd,
            }),
            (None, None) => {}
        }
    }
    Ok(out)
}

/// 只返回需要动作的项（`Identical` 被过滤掉）——预演计划用这个。
pub fn actionable(entries: &[SyncDiffEntry]) -> Vec<&SyncDiffEntry> {
    entries.iter().filter(|e| e.status.is_actionable()).collect()
}

/// 比较结果的摘要（UI 顶部一行字：`3 新增 / 2 更新 / 1 冲突`）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct SyncSummary {
    pub left_only: usize,
    pub right_only: usize,
    pub left_newer: usize,
    pub right_newer: usize,
    pub mismatch: usize,
    pub identical: usize,
}

impl SyncSummary {
    pub fn from(entries: &[SyncDiffEntry]) -> Self {
        let mut s = SyncSummary::default();
        for e in entries {
            match e.status {
                SyncStatus::LeftOnly => s.left_only += 1,
                SyncStatus::RightOnly => s.right_only += 1,
                SyncStatus::LeftNewer => s.left_newer += 1,
                SyncStatus::RightNewer => s.right_newer += 1,
                SyncStatus::SizeOrTypeMismatch => s.mismatch += 1,
                SyncStatus::Identical => s.identical += 1,
            }
        }
        s
    }

    /// 需要动作的总数。
    pub fn actionable_count(&self) -> usize {
        self.left_only + self.right_only + self.left_newer + self.right_newer + self.mismatch
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    fn tmp(name: &str) -> PathBuf {
        let p = std::env::temp_dir().join(format!("ffsync-{}-{}", name, std::process::id()));
        let _ = fs::remove_dir_all(&p);
        fs::create_dir_all(&p).unwrap();
        p
    }

    fn write(path: &Path, body: &str) {
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent).unwrap();
        }
        let mut f = fs::File::create(path).unwrap();
        f.write_all(body.as_bytes()).unwrap();
    }

    #[test]
    fn detects_left_only_and_right_only() {
        let l = tmp("l-only");
        let r = tmp("r-only");
        write(&l.join("a.txt"), "aaa");
        write(&r.join("b.txt"), "bbb");
        let entries = compare(&l, &r).unwrap();
        let a = entries.iter().find(|e| e.relative_path == "a.txt").unwrap();
        assert_eq!(a.status, SyncStatus::LeftOnly);
        let b = entries.iter().find(|e| e.relative_path == "b.txt").unwrap();
        assert_eq!(b.status, SyncStatus::RightOnly);
    }

    #[test]
    fn same_size_and_close_mtime_is_identical() {
        let l = tmp("ident-l");
        let r = tmp("ident-r");
        write(&l.join("same.txt"), "12345");
        write(&r.join("same.txt"), "12345");
        let entries = compare(&l, &r).unwrap();
        let e = entries.iter().find(|e| e.relative_path == "same.txt").unwrap();
        assert_eq!(e.status, SyncStatus::Identical);
    }

    #[test]
    fn size_difference_is_mismatch() {
        let l = tmp("size-l");
        let r = tmp("size-r");
        write(&l.join("x.txt"), "12345");
        write(&r.join("x.txt"), "1234567890");
        let entries = compare(&l, &r).unwrap();
        let e = entries.iter().find(|e| e.relative_path == "x.txt").unwrap();
        assert_eq!(e.status, SyncStatus::SizeOrTypeMismatch);
    }

    #[test]
    fn newer_side_is_reported() {
        let l = tmp("newer-l");
        let r = tmp("newer-r");
        write(&l.join("n.txt"), "same");
        write(&r.join("n.txt"), "same");
        // 把右侧 mtime 往前拨 60 秒
        let rp = r.join("n.txt");
        let f = fs::OpenOptions::new().write(true).open(&rp).unwrap();
        f.set_modified(SystemTime::now() - std::time::Duration::from_secs(60)).unwrap();
        let entries = compare(&l, &r).unwrap();
        let e = entries.iter().find(|e| e.relative_path == "n.txt").unwrap();
        assert_eq!(e.status, SyncStatus::LeftNewer, "左侧文件更新，应报 LeftNewer");
    }

    #[test]
    fn nested_paths_are_reported_relative() {
        let l = tmp("nested-l");
        let r = tmp("nested-r");
        write(&l.join("sub/deep/f.txt"), "x");
        let entries = compare(&l, &r).unwrap();
        assert!(entries.iter().any(|e| e.relative_path == "sub/deep/f.txt"),
                "嵌套路径必须以 / 分隔的相对路径上报");
    }

    #[test]
    fn actionable_filters_identical() {
        let l = tmp("act-l");
        let r = tmp("act-r");
        write(&l.join("only.txt"), "x");
        write(&l.join("both.txt"), "yy");
        write(&r.join("both.txt"), "yy");
        let entries = compare(&l, &r).unwrap();
        let act = actionable(&entries);
        assert_eq!(act.len(), 1);
        assert_eq!(act[0].relative_path, "only.txt");
    }

    #[test]
    fn summary_counts_each_status() {
        let l = tmp("sum-l");
        let r = tmp("sum-r");
        write(&l.join("a"), "1");
        write(&r.join("b"), "2");
        write(&l.join("c"), "33");
        write(&r.join("c"), "33");
        let entries = compare(&l, &r).unwrap();
        let s = SyncSummary::from(&entries);
        assert_eq!(s.left_only, 1);
        assert_eq!(s.right_only, 1);
        assert_eq!(s.identical, 1);
        assert_eq!(s.actionable_count(), 2);
    }

    #[test]
    fn missing_root_is_error() {
        let l = tmp("err-l");
        let r = l.join("does-not-exist");
        assert!(compare(&l, &r).is_err(), "右根不存在必须报错，不能静默返回空差异");
    }
}