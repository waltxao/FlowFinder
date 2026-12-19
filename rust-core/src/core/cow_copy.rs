//! Copy-on-Write file copy via macOS `clonefile(2)`.
//!
//! On APFS, `clonefile()` creates a new file that shares all of its data
//! extents with the source file — the copy is effectively instantaneous and
//! consumes no extra space until one of the two files is modified
//! (Copy-on-Write).  This module wraps the syscall and transparently falls
//! back to `std::fs::copy` whenever CoW is not available:
//!
//! - different volumes (`EXDEV`)
//! - filesystem without clonefile support (`ENOTSUP` / `EOPNOTSUPP`)
//! - non-APFS / unsupported filesystems (reported as `ENOTSUP` by clonefile
//!   and handled via the `std::fs::copy` fallback, not an up-front `statfs`
//!   check)
//!
//! `clonefile()` is part of libSystem on macOS 10.12+ and is linked directly
//! via an `extern "C"` block — no extra build flags are required.

use std::io;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

// errno values we react to.  These are the raw `errno` numbers as documented
// in `errno(3)` on macOS — we compare against `io::Error::raw_os_error()`
// rather than the `libc::EXDEV` constants because the latter are not all
// exported on every target and the numeric values are stable ABI.
//
// - `EXDEV`        (18)  : cross-device link — the two paths live on
//                          different volumes, clonefile cannot work.
// - `ENOTSUP`      (45)  : operation not supported — the filesystem does not
//                          implement clonefile (e.g. HFS+, SMB, NFS).
// - `EOPNOTSUPP`   (102) : the BSD alias many callers/filesystems report
//                          instead of ENOTSUP; must fall back as well (P0-2).
#[cfg(target_os = "macos")]
mod native {
    use std::ffi::CString;
    use std::os::raw::c_char;
    use std::os::unix::ffi::OsStrExt;
    use std::os::unix::fs::MetadataExt;
    use std::path::Path;
    use std::io;

    extern "C" {
        /// `clonefile(src, dst, flags)` — create a Copy-on-Write clone of `src`
        /// at path `dst`.  Returns 0 on success, -1 on error (errno set).
        ///
        /// Declared in `<sys/clonefile.h>` and exported by libSystem.
        pub fn clonefile(src: *const c_char, dst: *const c_char, flags: u32) -> std::os::raw::c_int;
    }

    /// Return the device id (`st_dev`) of the file at `path`.
    pub fn get_device_id(path: &Path) -> io::Result<u64> {
        let metadata = std::fs::metadata(path)?;
        Ok(metadata.dev())
    }

    /// Attempt a CoW clone via `clonefile()`. Returns the bytes copied on
    /// success, or an `io::Error` (which may carry `EXDEV`/`ENOTSUP` so the
    /// caller can fall back).
    pub fn try_clonefile(src: &Path, dst: &Path) -> io::Result<u64> {
        let src_c = CString::new(src.as_os_str().as_bytes())
            .map_err(|e| io::Error::new(io::ErrorKind::InvalidInput, e))?;
        let dst_c = CString::new(dst.as_os_str().as_bytes())
            .map_err(|e| io::Error::new(io::ErrorKind::InvalidInput, e))?;

        // Safety: both pointers are valid NUL-terminated C strings backed by
        // the owning `CString`s which outlive the call.  `flags == 0` means
        // "no special behaviour".
        let ret = unsafe { clonefile(src_c.as_ptr(), dst_c.as_ptr(), 0) };

        if ret == 0 {
            let metadata = std::fs::metadata(dst)?;
            Ok(metadata.len())
        } else {
            Err(io::Error::last_os_error())
        }
    }
}

/// 判断两个路径是否指向同一个物理文件（硬链接 / 软链接解析后同一 inode）。
///
/// 两端都用 `metadata()`（跟随符号链接）取 `(st_dev, st_ino)` 比较；目标不存在或
/// 无法 stat 时返回 `Ok(false)`，由后续实际写入步骤给出错误。P0-2：只按字面路径
/// 比较会漏掉软/硬链接，可能在"替换"时把源文件自己删掉。
pub fn is_same_physical_file(a: &Path, b: &Path) -> io::Result<bool> {
    let a_meta = std::fs::metadata(a)?;
    let b_meta = match std::fs::metadata(b) {
        Ok(meta) => meta,
        Err(_) => return Ok(false),
    };
    Ok(a_meta.dev() == b_meta.dev() && a_meta.ino() == b_meta.ino())
}

/// 在 `dst` 所在父目录生成一个当前不存在的唯一临时/备份路径（同目录 rename 才是同卷换名）。
pub fn unique_sibling_temp_path(dst: &Path) -> io::Result<PathBuf> {
    static COUNTER: AtomicU64 = AtomicU64::new(0);

    let parent = match dst.parent() {
        Some(p) if !p.as_os_str().is_empty() => p,
        _ => Path::new("."),
    };
    let stem = dst
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| "target".to_string());
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    for _ in 0..64 {
        let seq = COUNTER.fetch_add(1, Ordering::Relaxed);
        let candidate = parent.join(format!(
            ".{}.fftmp.{}.{}.{}",
            stem,
            std::process::id(),
            nanos,
            seq
        ));
        if std::fs::symlink_metadata(&candidate).is_err() {
            return Ok(candidate);
        }
    }
    Err(io::Error::new(
        io::ErrorKind::AlreadyExists,
        "无法在目标目录创建唯一临时文件名",
    ))
}

/// 把 `src` 的完整内容写入尚不存在的 `tmp`（同卷 APFS 优先 clonefile）。
fn write_file_to_temp(src: &Path, tmp: &Path) -> io::Result<u64> {
    #[cfg(target_os = "macos")]
    {
        // - `EXDEV`      (18)  : tmp 与 src 不在同一卷，clonefile 不可能成功。
        // - `ENOTSUP`    (45)  : 文件系统不支持 clonefile（HFS+ / SMB / NFS 等）。
        // - `EOPNOTSUPP` (102) : BSD 别名 errno，同样必须回退到逐字节复制。
        const EXDEV: i32 = 18;
        const ENOTSUP: i32 = 45;
        const EOPNOTSUPP: i32 = 102;

        let src_dev = native::get_device_id(src)?;
        let parent = match tmp.parent() {
            Some(p) if !p.as_os_str().is_empty() => p,
            _ => Path::new("."),
        };
        let tmp_dev = native::get_device_id(parent)?;
        if src_dev == tmp_dev {
            match native::try_clonefile(src, tmp) {
                Ok(bytes) => return Ok(bytes),
                Err(err) => {
                    let errno = err.raw_os_error().unwrap_or(0);
                    if errno == EXDEV || errno == ENOTSUP || errno == EOPNOTSUPP {
                        return std::fs::copy(src, tmp);
                    }
                    return Err(err);
                }
            }
        }
    }
    // Different volumes (or non-macOS) — clonefile is impossible, use standard copy.
    std::fs::copy(src, tmp)
}

/// Copy a file, using `clonefile()` on same-volume APFS, `std::fs::copy`
/// otherwise.
///
/// P0-2 覆盖语义：先把完整内容写进 `dst` 同目录的唯一临时路径，成功后
/// `rename(tmp, dst)` 原子换入；写入或换入任一步失败都只清理临时路径，
/// 原 `dst` 保持不动（旧的「先删 dst 再复制」在失败时会永久丢失原文件）。
/// 源与目标指向同一物理文件（含软/硬链接）时直接返回 `InvalidInput`，绝不进入替换流程。
///
/// On success returns the number of bytes "copied" (the file size reported by
/// the destination metadata — for a CoW clone this is the logical size, not
/// the zero physical bytes that were actually written).
/// Check the final target before a temporary directory can appear inside the input tree.
/// Resolve the nearest existing ancestor even when the final component is new.
pub(crate) fn check_transfer(src: &Path, dst: &Path) -> io::Result<()> {
    let invalid = || io::Error::new(io::ErrorKind::InvalidInput, "源和目标相同或互相包含");
    let source = std::fs::metadata(src)?;
    let target = match std::fs::metadata(dst) {
        Ok(meta) => Some(meta),
        Err(err) if err.kind() == io::ErrorKind::NotFound => None,
        Err(err) => return Err(err),
    };
    if let Some(other) = &target {
        if (source.dev(), source.ino()) == (other.dev(), other.ino()) {
            return Err(invalid());
        }
    }
    if !source.is_dir() && !target.as_ref().is_some_and(|v| v.is_dir()) {
        return Ok(());
    }
    let source_path = src.canonicalize()?;
    for ancestor in dst.ancestors() {
        let path = if ancestor.as_os_str().is_empty() { Path::new(".") } else { ancestor };
        match path.canonicalize() {
            Ok(resolved) => {
                if resolved.starts_with(&source_path)
                    || (ancestor == dst && source_path.starts_with(&resolved)) {
                    return Err(invalid());
                }
                return Ok(());
            }
            Err(err) if err.kind() == io::ErrorKind::NotFound => continue,
            Err(err) => return Err(err),
        }
    }
    Err(invalid())
}

pub fn copy_file_cow(src: &Path, dst: &Path) -> io::Result<u64> {
    // Handle directories recursively — clonefile can clone an empty directory
    // but not a populated one, and std::fs::copy does not work on directories.
    let src_meta = std::fs::metadata(src)?;
    if src_meta.is_dir() {
        check_transfer(src, dst)?;
        return copy_dir_recursive(src, dst);
    }

    // 同一物理文件（含软/硬链接）：直接报错，严禁删除或替换目标。
    if is_same_physical_file(src, dst)? {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            format!("源与目标指向同一文件，无法替换: {}", dst.display()),
        ));
    }

    let tmp_path = unique_sibling_temp_path(dst)?;

    // 1) 完整写入临时路径（dst 原文件此时完全未被触碰）。
    let bytes = match write_file_to_temp(src, &tmp_path) {
        Ok(bytes) => bytes,
        Err(err) => {
            let _ = std::fs::remove_file(&tmp_path);
            return Err(err);
        }
    };

    // 2) 原子换入；失败只清理临时路径，原 dst 保持不动。
    if let Err(rename_err) = std::fs::rename(&tmp_path, dst) {
        let _ = std::fs::remove_file(&tmp_path);
        return Err(io::Error::new(
            rename_err.kind(),
            format!(
                "替换目标 {} 失败: {} (errno={:?})",
                dst.display(),
                rename_err,
                rename_err.raw_os_error()
            ),
        ));
    }

    Ok(bytes)
}

/// Recursively copy a directory tree.
///
/// Creates the destination directory and copies all contents recursively,
/// using `copy_file_cow` for each entry so that individual files still
/// benefit from CoW cloning on APFS.
fn copy_dir_recursive(src: &Path, dst: &Path) -> io::Result<u64> {
    std::fs::create_dir_all(dst)?;

    let mut total_bytes: u64 = 0;

    for entry in std::fs::read_dir(src)? {
        let entry = entry?;
        let src_path = entry.path();
        let file_name = entry.file_name();
        let dst_path = dst.join(&file_name);

        let file_type = entry.file_type()?;
        if file_type.is_dir() {
            total_bytes += copy_dir_recursive(&src_path, &dst_path)?;
        } else if file_type.is_symlink() {
            let target = std::fs::read_link(&src_path)?;
            std::os::unix::fs::symlink(&target, &dst_path)?;
        } else {
            total_bytes += copy_file_cow(&src_path, &dst_path)?;
        }
    }

    Ok(total_bytes)
}

/// Remove a path, whether it is a file or directory.
///
/// Used by `task_submit_move` for the cross-volume copy+delete path:
/// `std::fs::remove_file` fails on directories, so this helper picks
/// the right removal function based on the file type.
pub fn remove_path(path: &Path) -> io::Result<()> {
    let meta = std::fs::symlink_metadata(path)?;
    if meta.is_dir() {
        std::fs::remove_dir_all(path)
    } else {
        std::fs::remove_file(path)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use tempfile::TempDir;

    fn assert_no_temp_leftovers(dir: &Path) {
        for entry in fs::read_dir(dir).unwrap() {
            let name = entry.unwrap().file_name().to_string_lossy().into_owned();
            assert!(
                !name.contains(".fftmp."),
                "临时文件未清理: {}",
                name
            );
        }
    }

    /// P0-2 回归：覆盖同名目标成功时内容被替换，且不残留临时文件。
    #[test]
    fn test_overwrite_existing_destination_replaces_content() {
        let tmp = TempDir::new().unwrap();
        let src = tmp.path().join("src.txt");
        let dst = tmp.path().join("dst.txt");
        fs::write(&src, "new content").unwrap();
        fs::write(&dst, "old content").unwrap();

        let bytes = copy_file_cow(&src, &dst).unwrap();
        assert_eq!(bytes, 11);
        assert_eq!(fs::read_to_string(&dst).unwrap(), "new content");
        assert_eq!(fs::read_to_string(&src).unwrap(), "new content");
        assert_no_temp_leftovers(tmp.path());
    }

    /// P0-2 回归：完整写入临时文件之后换入失败（目标是非空目录），
    /// 原目标必须原样保留，临时文件必须清理。
    #[test]
    fn test_failed_overwrite_preserves_existing_destination() {
        let tmp = TempDir::new().unwrap();
        let src = tmp.path().join("src.txt");
        let dst = tmp.path().join("dst_dir");
        fs::write(&src, "new content").unwrap();
        fs::create_dir(&dst).unwrap();
        fs::write(dst.join("keep.txt"), "original").unwrap();

        let result = copy_file_cow(&src, &dst);
        assert!(result.is_err(), "文件覆盖到非空目录应失败");
        assert!(dst.is_dir(), "原目标目录必须仍在");
        assert_eq!(
            fs::read_to_string(dst.join("keep.txt")).unwrap(),
            "original",
            "原目标内容不得丢失"
        );
        assert_no_temp_leftovers(tmp.path());
    }

    /// P0-2 回归：目标硬链接到源（同一 inode，路径字面不同）必须拒绝，
    /// 绝不能删除/改写其中任何一个名字。
    #[test]
    fn test_hardlink_to_source_is_rejected_and_both_names_survive() {
        let tmp = TempDir::new().unwrap();
        let src = tmp.path().join("src.txt");
        let dst = tmp.path().join("dst_link.txt");
        fs::write(&src, "precious").unwrap();
        fs::hard_link(&src, &dst).unwrap();

        assert!(is_same_physical_file(&src, &dst).unwrap());
        let result = copy_file_cow(&src, &dst);
        assert!(result.is_err(), "同物理文件必须返回错误");
        assert_eq!(result.unwrap_err().kind(), io::ErrorKind::InvalidInput);
        assert_eq!(fs::read_to_string(&src).unwrap(), "precious");
        assert_eq!(fs::read_to_string(&dst).unwrap(), "precious");
        assert_no_temp_leftovers(tmp.path());
    }

    /// P0-2 回归：目标是软链接、指向源文件时同样视为同一物理文件并拒绝。
    #[test]
    fn test_symlink_to_source_is_rejected_and_source_survives() {
        let tmp = TempDir::new().unwrap();
        let src = tmp.path().join("src.txt");
        let dst = tmp.path().join("dst_symlink.txt");
        fs::write(&src, "precious").unwrap();
        std::os::unix::fs::symlink(&src, &dst).unwrap();

        assert!(is_same_physical_file(&src, &dst).unwrap());
        let result = copy_file_cow(&src, &dst);
        assert!(result.is_err(), "软链接指向源必须返回错误");
        assert_eq!(result.unwrap_err().kind(), io::ErrorKind::InvalidInput);
        assert_eq!(fs::read_to_string(&src).unwrap(), "precious");
        assert!(fs::symlink_metadata(&dst).unwrap().file_type().is_symlink());
        assert_no_temp_leftovers(tmp.path());
    }

}
