//! 目录同步比对（对标 Path Finder FolderSync）。v0.8.1 Task 4.2。
//!
//! 职责边界：**只比对，不动文件**。写操作交给 `parallel_ops` / `file_ops`，
//! 这样 UI 侧可以先出「预演计划（Dry-Run Plan）」，用户确认后才执行。
//!
//! 默认快速模式比对 `size + mtime`；mtime 差异落在容差内且 size 相同则判 `Identical`
//! （不同文件系统的时间戳精度不同，2 秒容差可吸收 FAT/exFAT 的 2 秒粒度）。
//! 精确模式由调用方决定是否进一步算 BLAKE3，本模块不擅自读全文件。

use std::collections::{BTreeMap, HashSet};
use std::fs;
use std::os::unix::fs::MetadataExt;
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

fn mtime_secs(meta: &fs::Metadata) -> u64 {
    meta.modified()
        .ok()
        .and_then(|t| t.duration_since(SystemTime::UNIX_EPOCH).ok())
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

fn collect(root: &Path) -> Result<BTreeMap<String, (u64, u64, bool)>, String> {
    // 返回 path -> (size, mtime_secs, is_directory)；目录 size 记 0。
    if !root.is_dir() {
        return Err(format!("不是目录: {}", root.display()));
    }
    let mut out = BTreeMap::new();
    // P0-3：记录已访问真实目录的 (st_dev, st_ino)，防止任何形式的目录环。
    let mut visited: HashSet<(u64, u64)> = HashSet::new();
    if let Ok(meta) = fs::metadata(root) {
        visited.insert((meta.dev(), meta.ino()));
    }
    let mut stack: Vec<PathBuf> = vec![root.to_path_buf()];
    while let Some(dir) = stack.pop() {
        let entries = fs::read_dir(&dir)
            .map_err(|e| format!("扫描不完整，无法读取 {}: {}", dir.display(), e))?;
        for entry in entries {
            let entry = entry.map_err(|e| format!("扫描不完整，目录项 {}: {}", dir.display(), e))?;
            let path = entry.path();
            // P0-3：用 symlink_metadata（lstat）读取条目自身，软链不再被 `entry.metadata()` 穿透成目录。
            let meta = fs::symlink_metadata(&path)
                .map_err(|e| format!("扫描不完整，元数据 {}: {}", path.display(), e))?;
            let file_type = meta.file_type();
            if file_type.is_symlink() {
                // 断链（目标无法解析）→ 记录警告并跳过，不中断整次 collect()。
                if let Err(e) = fs::metadata(&path) {
                    log::warn!("folder_sync: 跳过断链/不可读取的符号链接 {}: {}", path.display(), e);
                    continue;
                }
                // 有效符号链接：按条目自身记为非目录，不跟随、不递归。
                out.insert(relative_path(root, &path), (meta.len(), mtime_secs(&meta), false));
                continue;
            }
            let is_dir = file_type.is_dir();
            let size = if is_dir { 0 } else { meta.len() };
            out.insert(relative_path(root, &path), (size, mtime_secs(&meta), is_dir));
            if is_dir {
                let key = (meta.dev(), meta.ino());
                if visited.insert(key) {
                    stack.push(path);
                } else {
                    log::warn!("folder_sync: 目录已访问，跳过以防环 {}", path.display());
                }
            }
        }
    }
    Ok(out)
}

fn same_contents(a: &Path, b: &Path, len: u64) -> std::io::Result<bool> {
    use std::io::Read;
    let ma = fs::symlink_metadata(a)?;
    let mb = fs::symlink_metadata(b)?;
    if ma.is_symlink() && mb.is_symlink() {
        return Ok(fs::read_link(a)? == fs::read_link(b)?);
    }
    if !ma.is_file() || !mb.is_file() { return Ok(false); }
    let mut a = fs::File::open(a)?;
    let mut b = fs::File::open(b)?;
    let (mut x, mut y) = ([0; 16384], [0; 16384]);
    let mut left = len;
    while left > 0 {
        let n = left.min(x.len() as u64) as usize;
        a.read_exact(&mut x[..n])?;
        b.read_exact(&mut y[..n])?;
        if x[..n] != y[..n] { return Ok(false); }
        left -= n as u64;
    }
    Ok(a.read(&mut x)? == 0 && b.read(&mut y)? == 0)
}

/// 比对两个目录树，返回按路径排序的差异列表（含 Identical 项，便于 UI 显示总览）。
pub fn compare(left: &Path, right: &Path) -> Result<Vec<SyncDiffEntry>, String> {
    let lhs = fs::canonicalize(left).map_err(|e| e.to_string())?;
    let rhs = fs::canonicalize(right).map_err(|e| e.to_string())?;
    if lhs.starts_with(&rhs) || rhs.starts_with(&lhs) {
        return Err("同步目录不得相同或相互嵌套".into());
    }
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
                    if same_contents(&left.join(key), &right.join(key), ls)
                        .map_err(|e| format!("无法核对内容 {}: {}", key, e))? {
                        SyncStatus::Identical
                    } else {
                        SyncStatus::SizeOrTypeMismatch
                    }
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
    fn equal_lengths_and_nested_roots_are_not_safe_matches() {
        let l = tempfile::tempdir().unwrap();
        let r = tempfile::tempdir().unwrap();
        write(&l.path().join("same.txt"), "abc");
        write(&r.path().join("same.txt"), "xyz");
        assert_ne!(compare(l.path(), r.path()).unwrap()[0].status, SyncStatus::Identical);
        fs::create_dir(l.path().join("sub")).unwrap();
        assert!(compare(l.path(), &l.path().join("sub")).is_err());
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

    /// P0-3 回归：指向祖先/自身的循环软链不得死循环，正常条目照常比对。
    #[test]
    fn cyclic_symlinks_do_not_loop_and_entry_is_not_traversed() {
        let l = tmp("cycle-l");
        let r = tmp("cycle-r");
        write(&l.join("a.txt"), "aaa");
        write(&r.join("a.txt"), "aaa");
        let sub = l.join("sub");
        fs::create_dir(&sub).unwrap();
        write(&sub.join("inner.txt"), "iii");
        std::os::unix::fs::symlink(&l, sub.join("loop_to_root")).unwrap();
        std::os::unix::fs::symlink(&sub, sub.join("loop_to_self")).unwrap();

        let (tx, rx) = std::sync::mpsc::channel();
        let left = l.clone();
        let right = r.clone();
        std::thread::spawn(move || {
            let _ = tx.send(compare(&left, &right));
        });
        let result = rx
            .recv_timeout(std::time::Duration::from_secs(15))
            .expect("含循环软链的目录比对必须有限时间返回，不得死循环");
        let entries = result.unwrap();
        let a = entries.iter().find(|e| e.relative_path == "a.txt").unwrap();
        assert_eq!(a.status, SyncStatus::Identical);
        let inner = entries.iter().find(|e| e.relative_path == "sub/inner.txt").unwrap();
        assert_eq!(inner.status, SyncStatus::LeftOnly);
        // 软链本身按条目记录且不当作目录；绝不能出现穿透其后的子路径。
        let loop_entry = entries
            .iter()
            .find(|e| e.relative_path == "sub/loop_to_root")
            .expect("有效软链本身应被记录为一条非目录条目");
        assert!(!loop_entry.is_directory, "软链不得被当作目录");
        assert!(
            entries.iter().all(|e| !e.relative_path.contains("loop_to_root/")),
            "不得穿透循环软链递归"
        );
    }

    /// P0-3 回归：断链只告警跳过，不得让整次 collect()/compare() 失败。
    #[test]
    fn broken_symlink_is_skipped_without_aborting_compare() {
        let l = tmp("broken-l");
        let r = tmp("broken-r");
        write(&l.join("keep.txt"), "keep");
        write(&r.join("keep.txt"), "keep");
        std::os::unix::fs::symlink("/nonexistent/flowfinder-folder-sync-target", l.join("broken_link")).unwrap();

        let entries = compare(&l, &r).expect("断链不得中断整次比对");
        let keep = entries.iter().find(|e| e.relative_path == "keep.txt").unwrap();
        assert_eq!(keep.status, SyncStatus::Identical);
        assert!(
            entries.iter().all(|e| e.relative_path != "broken_link"),
            "断链应被告警跳过，不进入差异结果"
        );
    }

    /// P0-3：指向真实目录的有效软链不得被穿透递归。
    #[test]
    fn symlink_to_directory_is_not_recursed_into() {
        let l = tmp("dirlink-l");
        let r = tmp("dirlink-r");
        let outside = tmp("dirlink-outside");
        write(&outside.join("secret.txt"), "s");
        write(&l.join("a.txt"), "a");
        std::os::unix::fs::symlink(&outside, l.join("linked_dir")).unwrap();

        let entries = compare(&l, &r).unwrap();
        assert!(entries.iter().any(|e| e.relative_path == "a.txt"));
        assert!(entries.iter().all(|e| !e.relative_path.contains("linked_dir/")), "软链目录不得被穿透");
        let link = entries.iter().find(|e| e.relative_path == "linked_dir").unwrap();
        assert!(!link.is_directory);
    }

    #[test]
    fn missing_root_is_error() {
        let l = tmp("err-l");
        let r = l.join("does-not-exist");
        assert!(compare(&l, &r).is_err(), "右根不存在必须报错，不能静默返回空差异");
    }
}
