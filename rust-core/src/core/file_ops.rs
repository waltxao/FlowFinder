//! File operations: copy, move, rename, delete, and directory creation.
//!
//! This module provides high-level file operations with proper error handling
//! and CoW (Copy-on-Write) support via the `cow_copy` module for efficient
//! file copying on APFS.

use std::io;
use std::path::Path;

use crate::core::cow_copy;

/// Copy a file from `src` to `dst`.
///
/// Uses CoW cloning when available (same-volume APFS), falling back to
/// standard byte-for-byte copy otherwise. For directories, copies recursively.
///
/// # Errors
///
/// Returns an `io::Error` if the source does not exist, the destination
/// cannot be written, or a CoW clone fails with an unrecoverable error.
pub fn copy_file(src: &Path, dst: &Path) -> io::Result<u64> {
    cow_copy::copy_file_cow(src, dst)
}

/// Move a file or directory from `src` to `dst`.
///
/// Attempts a fast rename first. If `src` and `dst` are on different
/// volumes, falls back to copy + delete.
///
/// # Errors
///
/// Returns an `io::Error` if the source does not exist or cannot be moved.
pub fn move_file(src: &Path, dst: &Path) -> io::Result<()> {
    const EXDEV: i32 = 18;
    const EEXIST: i32 = 17;
    const ENOTEMPTY: i32 = 66;

    // P0-2：同一物理文件（软链接 / 硬链接指向同一 inode，或字面同路径）
    // 直接返回明确错误，绝不删除或替换目标。
    if cow_copy::is_same_physical_file(src, dst)? {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            format!("源与目标指向同一文件，无法替换: {}", dst.display()),
        ));
    }

    // Try rename first (same volume, fast)
    match std::fs::rename(src, dst) {
        Ok(()) => return Ok(()),
        Err(e) => {
            let errno = e.raw_os_error().unwrap_or(0);
            // ENOTEMPTY / EEXIST → 目标已存在（冲突弹窗选择"替换"时）。
            // rename 不能直接覆盖已存在的非空目录：改为「旧目标改名挪到同目录备份
            // → 换入 src → 成功后删备份；换入失败则把备份挪回原位」，任何一步失败
            // 都不会让原目标永久丢失（P0-2）。
            if errno == ENOTEMPTY || errno == EEXIST {
                return swap_in_over_existing(src, dst);
            }
            // If it's a cross-device error, fall back to copy + delete
            if errno != EXDEV {
                return Err(e);
            }
        }
    }

    // Cross-volume: copy then delete.
    // copy_file_cow 内部已是「同目录临时文件写完整 → rename 换入」，失败时原目标不动。
    cow_copy::copy_file_cow(src, dst)?;
    cow_copy::remove_path(src)?;
    Ok(())
}

/// 目标已存在且单次 rename 无法覆盖（非空目录）时的安全换入：
/// 先把旧目标改名挪到同目录唯一备份路径，再把 src 换入 dst；
/// 换入失败则把备份挪回 dst，原目标保持原样；成功后清理备份。
fn swap_in_over_existing(src: &Path, dst: &Path) -> io::Result<()> {
    if std::fs::symlink_metadata(dst).is_err() {
        // 目标在两次调用之间已消失：直接重试一次 rename。
        return std::fs::rename(src, dst);
    }
    let backup = cow_copy::unique_sibling_temp_path(dst)?;
    std::fs::rename(dst, &backup)?;
    match std::fs::rename(src, dst) {
        Ok(()) => {
            // 新目标已换入成功；备份清理失败只可能留下备份残留，不应把成功报成失败。
            let _ = cow_copy::remove_path(&backup);
            Ok(())
        }
        Err(e) => {
            // 换入失败：把原目标挪回原位后再返回错误。
            let _ = std::fs::rename(&backup, dst);
            Err(e)
        }
    }
}

/// Delete a file at `path`.
///
/// # Errors
///
/// Returns an `io::Error` if the file does not exist or cannot be deleted.
pub fn delete_file(path: &Path) -> io::Result<()> {
    std::fs::remove_file(path)
}

/// Delete a directory and all its contents at `path`.
///
/// # Errors
///
/// Returns an `io::Error` if the directory does not exist or cannot be deleted.
pub fn delete_dir(path: &Path) -> io::Result<()> {
    std::fs::remove_dir_all(path)
}

/// Create a directory and all parent directories at `path`.
///
/// # Errors
///
/// Returns an `io::Error` if the directory cannot be created.
pub fn create_dir(path: &Path) -> io::Result<()> {
    std::fs::create_dir_all(path)
}

/// Rename a file or directory from `src` to `dst`.
///
/// This is a thin wrapper around `std::fs::rename`.
///
/// # Errors
///
/// Returns an `io::Error` if the source does not exist or the destination
/// cannot be written.
pub fn rename(src: &Path, dst: &Path) -> io::Result<()> {
    std::fs::rename(src, dst)
}

// ── Tests ───────────────────────────────────────────────────────────

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use tempfile::TempDir;

    #[test]
    fn test_copy_file() {
        let tmp = TempDir::new().unwrap();
        let src = tmp.path().join("source.txt");
        let dst = tmp.path().join("dest.txt");

        fs::write(&src, "hello world").unwrap();

        let bytes = copy_file(&src, &dst).unwrap();
        assert_eq!(bytes, 11);
        assert_eq!(fs::read_to_string(&dst).unwrap(), "hello world");
    }

    #[test]
    fn test_copy_file_overwrite() {
        let tmp = TempDir::new().unwrap();
        let src = tmp.path().join("source.txt");
        let dst = tmp.path().join("dest.txt");

        fs::write(&src, "new content").unwrap();
        fs::write(&dst, "old content").unwrap();

        // Remove destination first to allow overwrite (clonefile doesn't overwrite)
        fs::remove_file(&dst).unwrap();

        let bytes = copy_file(&src, &dst).unwrap();
        assert_eq!(bytes, 11);
        assert_eq!(fs::read_to_string(&dst).unwrap(), "new content");
    }

    #[test]
    fn test_copy_dir_recursive() {
        let tmp = TempDir::new().unwrap();
        let src = tmp.path().join("srcdir");
        let dst = tmp.path().join("dstdir");

        fs::create_dir(&src).unwrap();
        fs::write(src.join("file1.txt"), "content1").unwrap();
        fs::create_dir(src.join("subdir")).unwrap();
        fs::write(src.join("subdir/file2.txt"), "content2").unwrap();

        let bytes = copy_file(&src, &dst).unwrap();
        assert!(bytes > 0);
        assert!(dst.exists());
        assert_eq!(fs::read_to_string(dst.join("file1.txt")).unwrap(), "content1");
        assert_eq!(fs::read_to_string(dst.join("subdir/file2.txt")).unwrap(), "content2");
    }

    #[test]
    fn test_move_file_same_volume() {
        let tmp = TempDir::new().unwrap();
        let src = tmp.path().join("source.txt");
        let dst = tmp.path().join("dest.txt");

        fs::write(&src, "move me").unwrap();

        move_file(&src, &dst).unwrap();
        assert!(!src.exists());
        assert!(dst.exists());
        assert_eq!(fs::read_to_string(&dst).unwrap(), "move me");
    }

    #[test]
    fn test_delete_file() {
        let tmp = TempDir::new().unwrap();
        let file = tmp.path().join("delete_me.txt");

        fs::write(&file, "delete me").unwrap();
        assert!(file.exists());

        delete_file(&file).unwrap();
        assert!(!file.exists());
    }

    #[test]
    fn test_delete_file_not_found() {
        let tmp = TempDir::new().unwrap();
        let file = tmp.path().join("nonexistent.txt");

        let result = delete_file(&file);
        assert!(result.is_err());
    }

    #[test]
    fn test_delete_dir() {
        let tmp = TempDir::new().unwrap();
        let dir = tmp.path().join("deletedir");

        fs::create_dir(&dir).unwrap();
        fs::write(dir.join("file.txt"), "content").unwrap();

        delete_dir(&dir).unwrap();
        assert!(!dir.exists());
    }

    #[test]
    fn test_create_dir() {
        let tmp = TempDir::new().unwrap();
        let dir = tmp.path().join("newdir");

        assert!(!dir.exists());
        create_dir(&dir).unwrap();
        assert!(dir.exists());
        assert!(dir.is_dir());
    }

    #[test]
    fn test_create_dir_nested() {
        let tmp = TempDir::new().unwrap();
        let dir = tmp.path().join("a/b/c");

        assert!(!dir.exists());
        create_dir(&dir).unwrap();
        assert!(dir.exists());
        assert!(dir.is_dir());
    }

    #[test]
    fn test_rename() {
        let tmp = TempDir::new().unwrap();
        let src = tmp.path().join("old.txt");
        let dst = tmp.path().join("new.txt");

        fs::write(&src, "rename me").unwrap();

        rename(&src, &dst).unwrap();
        assert!(!src.exists());
        assert!(dst.exists());
        assert_eq!(fs::read_to_string(&dst).unwrap(), "rename me");
    }

    #[test]
    fn test_rename_dir() {
        let tmp = TempDir::new().unwrap();
        let src = tmp.path().join("olddir");
        let dst = tmp.path().join("newdir");

        fs::create_dir(&src).unwrap();
        fs::write(src.join("file.txt"), "content").unwrap();

        rename(&src, &dst).unwrap();
        assert!(!src.exists());
        assert!(dst.exists());
        assert!(dst.is_dir());
        assert_eq!(fs::read_to_string(dst.join("file.txt")).unwrap(), "content");
    }

    /// P0-2 回归：直接覆盖已存在的目标文件（不预先删除 dst）也必须成功换入新内容。
    #[test]
    fn test_copy_file_overwrite_existing_destination() {
        let tmp = TempDir::new().unwrap();
        let src = tmp.path().join("source.txt");
        let dst = tmp.path().join("dest.txt");
        fs::write(&src, "new content").unwrap();
        fs::write(&dst, "old content").unwrap();

        let bytes = copy_file(&src, &dst).unwrap();
        assert_eq!(bytes, 11);
        assert_eq!(fs::read_to_string(&dst).unwrap(), "new content");
        assert_no_temp_or_backup_leftovers(tmp.path());
    }

    /// P0-2 回归：move_file 遇到指向同一 inode 的硬链接目标必须拒绝，
    /// 两个名字与内容都必须原样保留（旧实现只比较字面路径）。
    #[test]
    fn test_move_file_rejects_hardlink_to_same_file() {
        let tmp = TempDir::new().unwrap();
        let src = tmp.path().join("source.txt");
        let dst = tmp.path().join("hardlink.txt");
        fs::write(&src, "must survive").unwrap();
        fs::hard_link(&src, &dst).unwrap();

        let result = move_file(&src, &dst);
        assert!(result.is_err(), "硬链接同物理文件必须返回错误");
        assert_eq!(result.unwrap_err().kind(), io::ErrorKind::InvalidInput);
        assert_eq!(fs::read_to_string(&src).unwrap(), "must survive");
        assert_eq!(fs::read_to_string(&dst).unwrap(), "must survive");
    }

    /// P0-2 回归：move_file 目标是已有文件时原子替换为新内容。
    #[test]
    fn test_move_file_overwrites_existing_file() {
        let tmp = TempDir::new().unwrap();
        let src = tmp.path().join("source.txt");
        let dst = tmp.path().join("dest.txt");
        fs::write(&src, "moved content").unwrap();
        fs::write(&dst, "old content").unwrap();

        move_file(&src, &dst).unwrap();
        assert!(!src.exists());
        assert_eq!(fs::read_to_string(&dst).unwrap(), "moved content");
        assert_no_temp_or_backup_leftovers(tmp.path());
    }

    /// P0-2 回归：move_file 用目录替换已有非空目录时，先备份旧目标再换入，
    /// 成功后清理备份、不留残留。
    #[test]
    fn test_move_dir_replacing_nonempty_dir_cleans_backup() {
        let tmp = TempDir::new().unwrap();
        let src = tmp.path().join("srcdir");
        let dst = tmp.path().join("dstdir");
        fs::create_dir(&src).unwrap();
        fs::write(src.join("new.txt"), "new").unwrap();
        fs::create_dir(&dst).unwrap();
        fs::write(dst.join("old.txt"), "old").unwrap();

        move_file(&src, &dst).unwrap();
        assert!(!src.exists(), "源目录应已移走");
        assert!(dst.is_dir());
        assert_eq!(fs::read_to_string(dst.join("new.txt")).unwrap(), "new");
        assert!(!dst.join("old.txt").exists(), "旧目标应被替换");
        assert_no_temp_or_backup_leftovers(tmp.path());
    }

    fn assert_no_temp_or_backup_leftovers(dir: &Path) {
        for entry in fs::read_dir(dir).unwrap() {
            let name = entry.unwrap().file_name().to_string_lossy().into_owned();
            assert!(!name.contains(".fftmp."), "临时/备份文件未清理: {}", name);
            assert!(!name.contains(".backup"), "备份文件未清理: {}", name);
        }
    }
}
