use rayon::prelude::*;
use std::io;
use std::path::Path;

/// 并行复制文件（使用 clonefile CoW）
pub fn parallel_copy_files(
    srcs: &[String],
    dst_dir: &str,
    progress: impl Fn(usize, usize) + Sync,
) -> Vec<(String, io::Result<()>)> {
    let total = srcs.len();
    let counter = std::sync::atomic::AtomicUsize::new(0);

    srcs.par_iter()
        .map(|src| {
            let result = copy_single(src, dst_dir);
            let done = counter.fetch_add(1, std::sync::atomic::Ordering::Relaxed) + 1;
            progress(done, total);
            (src.clone(), result)
        })
        .collect()
}

/// 并行移动文件
pub fn parallel_move_files(
    srcs: &[String],
    dst_dir: &str,
    progress: impl Fn(usize, usize) + Sync,
) -> Vec<(String, io::Result<()>)> {
    let total = srcs.len();
    let counter = std::sync::atomic::AtomicUsize::new(0);

    srcs.par_iter()
        .map(|src| {
            let result = move_single(src, dst_dir);
            let done = counter.fetch_add(1, std::sync::atomic::Ordering::Relaxed) + 1;
            progress(done, total);
            (src.clone(), result)
        })
        .collect()
}

/// 并行删除文件
pub fn parallel_delete_files(
    paths: &[String],
    progress: impl Fn(usize, usize) + Sync,
) -> Vec<(String, io::Result<()>)> {
    let total = paths.len();
    let counter = std::sync::atomic::AtomicUsize::new(0);

    paths
        .par_iter()
        .map(|path| {
            let result = if Path::new(path).is_dir() {
                std::fs::remove_dir_all(path)
            } else {
                std::fs::remove_file(path)
            };
            let done = counter.fetch_add(1, std::sync::atomic::Ordering::Relaxed) + 1;
            progress(done, total);
            (path.clone(), result)
        })
        .collect()
}

/// 原子替换目标路径（Task 7）。
///
/// 先让 `copy_into` 把内容写进目标目录内的唯一临时路径，写成功后再用 rename
/// 换入目标：
/// - 目标不存在 → `rename(temp, dst)` 直接落地；
/// - 目标已存在（文件/目录/符号链接）→ 先把旧目标 rename 成备份，再
///   `rename(temp, dst)`，成功后删除备份。
///
/// 任何一步失败都会清理临时文件，并保持**已存在的旧目标原样**：旧实现的
/// `copy_file_cow` 失败后直接 `remove_file(dst)`，冲突"替换"场景下会把用户
/// 原文件删掉。
fn replace_path_atomically<F>(dst: &Path, copy_into: F) -> io::Result<()>
where
    F: FnOnce(&Path) -> io::Result<()>,
{
    use std::sync::atomic::{AtomicU64, Ordering};
    static COUNTER: AtomicU64 = AtomicU64::new(0);

    // 临时文件必须与目标同目录，rename 才会是同一卷内的原子操作。
    let parent = match dst.parent() {
        Some(p) if !p.as_os_str().is_empty() => p,
        _ => Path::new("."),
    };
    let unique = format!(
        ".flowfinder-copy-{}-{}",
        std::process::id(),
        COUNTER.fetch_add(1, Ordering::Relaxed)
    );
    let temp = parent.join(&unique);
    let backup = parent.join(format!("{unique}.backup"));

    if let Err(e) = copy_into(&temp) {
        // 只清理临时产物：目标保持原样。
        let _ = crate::core::cow_copy::remove_path(&temp);
        return Err(e);
    }

    if std::fs::symlink_metadata(dst).is_ok() {
        // 目标已存在：先挪到备份，再换入新内容；换入失败则把备份挪回来。
        if let Err(e) = std::fs::rename(dst, &backup) {
            let _ = crate::core::cow_copy::remove_path(&temp);
            return Err(e);
        }
        if let Err(e) = std::fs::rename(&temp, dst) {
            let _ = std::fs::rename(&backup, dst);
            let _ = crate::core::cow_copy::remove_path(&temp);
            return Err(e);
        }
        // 备份删除失败不影响本次复制结果，但会留下 .backup 残留。
        let _ = crate::core::cow_copy::remove_path(&backup);
        return Ok(());
    }

    if let Err(e) = std::fs::rename(&temp, dst) {
        let _ = crate::core::cow_copy::remove_path(&temp);
        return Err(e);
    }
    Ok(())
}

fn copy_single(src: &str, dst_dir: &str) -> io::Result<()> {
    let src_path = Path::new(src);
    let file_name = src_path
        .file_name()
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "无法获取文件名"))?;
    let dst_path = Path::new(dst_dir).join(file_name);

    // Task 7：改为"先复制到临时路径再原子换入"，失败时不再碰已存在的目标。
    replace_path_atomically(&dst_path, |tmp| {
        crate::core::cow_copy::copy_file_cow(src_path, tmp).map(|_| ())
    })
}

fn move_single(src: &str, dst_dir: &str) -> io::Result<()> {
    let src_path = Path::new(src);
    let file_name = src_path
        .file_name()
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "无法获取文件名"))?;
    let dst_path = Path::new(dst_dir).join(file_name);

    // 修复替换语义 + 目录移动：
    // 1) ENOTEMPTY/EEXIST（目标已存在，冲突弹窗选"替换"）→ 先删目标（文件或目录）再 rename
    // 2) EXDEV（跨卷）→ 复制 + 删除源；删源用 remove_path（兼容目录，remove_file 对目录报 EPERM）
    match std::fs::rename(src, &dst_path) {
        Ok(()) => Ok(()),
        Err(e) => {
            let errno = e.raw_os_error().unwrap_or(0);
            const EEXIST: i32 = 17;
            const ENOTEMPTY: i32 = 66;
            const EXDEV: i32 = 18;
            if errno == ENOTEMPTY || errno == EEXIST {
                // 替换：删除旧目标后重试 rename（src == dst 保护）
                if src_path == dst_path {
                    return Err(io::Error::new(
                        io::ErrorKind::InvalidInput,
                        format!("源与目标相同，无法替换: {}", dst_path.display()),
                    ));
                }
                crate::core::cow_copy::remove_path(&dst_path)?;
                return std::fs::rename(src, &dst_path);
            }
            if errno != EXDEV {
                return Err(e);
            }
            // 跨卷：复制后删除源（remove_path 兼容目录，修复目录移动 EPERM）
            copy_single(src, dst_dir)?;
            crate::core::cow_copy::remove_path(src_path)?;
            Ok(())
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use tempfile::tempdir;

    /// Task 7: 失败时不得删除已存在的目标。
    #[test]
    fn test_failed_replace_leaves_existing_destination() {
        let dir = tempdir().unwrap();
        let src = dir.path().join("src.txt");
        let dst = dir.path().join("dst.txt");
        fs::write(&src, b"new").unwrap();
        fs::write(&dst, b"original").unwrap();

        let result = replace_path_atomically(&dst, |tmp| {
            fs::write(tmp, b"partial").unwrap();
            Err(io::Error::new(io::ErrorKind::Other, "simulated failure"))
        });

        assert!(result.is_err());
        assert_eq!(fs::read_to_string(&dst).unwrap(), "original");
        assert!(fs::read_dir(dir.path()).unwrap().all(|e| {
            !e.unwrap()
                .file_name()
                .to_string_lossy()
                .starts_with(".flowfinder-copy-")
        }));
    }

    /// Task 7: 成功时替换目标且不留临时文件。
    #[test]
    fn test_replace_overwrites_destination_without_leftovers() {
        let dir = tempdir().unwrap();
        let src = dir.path().join("src.txt");
        let dst = dir.path().join("dst.txt");
        fs::write(&src, b"new").unwrap();
        fs::write(&dst, b"original").unwrap();

        replace_path_atomically(&dst, |tmp| fs::copy(&src, tmp).map(|_| ())).unwrap();

        assert_eq!(fs::read_to_string(&dst).unwrap(), "new");
        assert!(fs::read_dir(dir.path()).unwrap().all(|e| {
            !e.unwrap()
                .file_name()
                .to_string_lossy()
                .starts_with(".flowfinder-copy-")
        }));
    }

    /// Task 7: 端到端——copy_single 失败时，已存在的同名目标保持原样
    ///（旧实现会 `remove_file(dst)` 把用户原文件删掉）。
    #[test]
    fn test_copy_single_failure_keeps_existing_destination() {
        let src_dir = tempdir().unwrap();
        let dst_dir = tempdir().unwrap();
        let dst = dst_dir.path().join("missing.txt");
        fs::write(&dst, b"original").unwrap();

        let missing_src = src_dir.path().join("missing.txt");
        let result = copy_single(
            missing_src.to_str().unwrap(),
            dst_dir.path().to_str().unwrap(),
        );

        assert!(result.is_err());
        assert_eq!(fs::read_to_string(&dst).unwrap(), "original");
        assert!(fs::read_dir(dst_dir.path()).unwrap().all(|e| {
            !e.unwrap()
                .file_name()
                .to_string_lossy()
                .starts_with(".flowfinder-copy-")
        }));
    }

    /// Task 7: 端到端——copy_single 覆盖已存在的同名文件，内容为新值且无残留。
    #[test]
    fn test_copy_single_replaces_existing_destination() {
        let src_dir = tempdir().unwrap();
        let dst_dir = tempdir().unwrap();
        let src = src_dir.path().join("dup.txt");
        let dst = dst_dir.path().join("dup.txt");
        fs::write(&src, b"new").unwrap();
        fs::write(&dst, b"original").unwrap();

        copy_single(src.to_str().unwrap(), dst_dir.path().to_str().unwrap()).unwrap();

        assert_eq!(fs::read_to_string(&dst).unwrap(), "new");
        assert!(fs::read_dir(dst_dir.path()).unwrap().all(|e| {
            !e.unwrap()
                .file_name()
                .to_string_lossy()
                .starts_with(".flowfinder-copy-")
        }));
    }

    #[test]
    fn test_parallel_copy_files() {
        let src_dir = tempdir().unwrap();
        let dst_dir = tempdir().unwrap();

        let srcs: Vec<String> = (0..3)
            .map(|i| {
                let path = src_dir.path().join(format!("file{}.txt", i));
                fs::write(&path, format!("content{}", i)).unwrap();
                path.to_str().unwrap().to_string()
            })
            .collect();

        let progress_count = std::sync::atomic::AtomicUsize::new(0);
        let results = parallel_copy_files(&srcs, dst_dir.path().to_str().unwrap(), |_, _| {
            progress_count.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        });

        assert_eq!(results.len(), 3);
        assert!(results.iter().all(|(_, r)| r.is_ok()));
        assert_eq!(progress_count.load(std::sync::atomic::Ordering::Relaxed), 3);

        for i in 0..3 {
            let dst = dst_dir.path().join(format!("file{}.txt", i));
            assert!(dst.exists());
        }
    }

    #[test]
    fn test_parallel_delete_files() {
        let dir = tempdir().unwrap();

        let paths: Vec<String> = (0..3)
            .map(|i| {
                let path = dir.path().join(format!("del{}.txt", i));
                fs::write(&path, b"data").unwrap();
                path.to_str().unwrap().to_string()
            })
            .collect();

        let results = parallel_delete_files(&paths, |_, _| {});
        assert_eq!(results.len(), 3);
        assert!(results.iter().all(|(_, r)| r.is_ok()));

        for p in &paths {
            assert!(!Path::new(p).exists());
        }
    }

    #[test]
    fn test_parallel_move_files() {
        let src_dir = tempdir().unwrap();
        let dst_dir = tempdir().unwrap();

        let srcs: Vec<String> = (0..3)
            .map(|i| {
                let path = src_dir.path().join(format!("move{}.txt", i));
                fs::write(&path, format!("content{}", i)).unwrap();
                path.to_str().unwrap().to_string()
            })
            .collect();

        let progress_count = std::sync::atomic::AtomicUsize::new(0);
        let results = parallel_move_files(&srcs, dst_dir.path().to_str().unwrap(), |_, _| {
            progress_count.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        });

        assert_eq!(results.len(), 3);
        assert!(results.iter().all(|(_, r)| r.is_ok()));
        assert_eq!(progress_count.load(std::sync::atomic::Ordering::Relaxed), 3);

        // Files must exist in destination with original content …
        for i in 0..3 {
            let dst = dst_dir.path().join(format!("move{}.txt", i));
            assert!(dst.exists(), "destination file {} should exist", i);
            assert_eq!(fs::read_to_string(&dst).unwrap(), format!("content{}", i));
        }
        // … and be gone from the source.
        for src in &srcs {
            assert!(!Path::new(src).exists(), "source should be gone: {}", src);
        }
    }
}
