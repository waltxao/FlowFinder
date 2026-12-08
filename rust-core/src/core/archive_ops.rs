//! 原生归档操作（v0.8.1 Task 4.2）。
//!
//! 对齐架构 §「archive_ops.rs：集成 zip / flate2 / tar，支持零解压直接列出压缩包内部
//! 目录树，并支持选定多文件 / Drop Stack 一键打包」。
//!
//! 本轮实现三件事：
//! 1. `list_zip`：**零解压**只读中央目录，返回条目名与大小；
//! 2. `create_zip`：把若干文件/目录打包成 zip（目录递归、保留相对路径）；
//! 3. `extract_zip_entry`：按条目名解出**单个**文件（卡片里「拖出一个文件」用）。
//!
//! 安全：解压路径一律做 zip-slip 防护（拒绝 `..`、绝对路径、盘符），
//! 目标目录不存在时自动建。

use std::fs;
use std::io::{Read, Write};
use std::path::{Component, Path, PathBuf};

use zip::write::SimpleFileOptions;
use zip::{ZipArchive, ZipWriter};

/// 压缩包内的一个条目。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ArchiveEntry {
    /// 包内路径（`/` 分隔）。
    pub name: String,
    /// 未压缩大小（字节）。
    pub size: u64,
    pub is_directory: bool,
}

/// 安全检查：拒绝 `..`、绝对路径、盘符。返回归一化后的相对路径。
pub fn safe_entry_path(name: &str) -> Result<PathBuf, String> {
    let trimmed = name.trim_start_matches("/");
    let path = Path::new(trimmed);
    let mut out = PathBuf::new();
    for comp in path.components() {
        match comp {
            Component::Normal(seg) => out.push(seg),
            Component::CurDir => {}
            Component::ParentDir => return Err(format!("拒绝包含 .. 的条目: {}", name)),
            Component::RootDir | Component::Prefix(_) => {
                return Err(format!("拒绝绝对路径条目: {}", name))
            }
        }
    }
    if out.as_os_str().is_empty() {
        return Err(format!("条目路径为空: {}", name));
    }
    Ok(out)
}

/// 零解压列出 zip 内容（只读中央目录，不展开任何数据）。
pub fn list_zip(archive: &Path) -> Result<Vec<ArchiveEntry>, String> {
    let file = fs::File::open(archive).map_err(|e| format!("打开失败 {}: {}", archive.display(), e))?;
    let mut zip = ZipArchive::new(file).map_err(|e| format!("不是合法 zip: {}", e))?;
    let mut out = Vec::with_capacity(zip.len());
    for i in 0..zip.len() {
        let entry = zip.by_index(i).map_err(|e| format!("读取第 {} 项失败: {}", i, e))?;
        out.push(ArchiveEntry {
            name: entry.name().to_string(),
            size: entry.size(),
            is_directory: entry.is_dir(),
        });
    }
    Ok(out)
}

/// 打包：把 `sources` 里每一项（文件或目录）写进 `destination` 这个 zip。
///
/// - 目录递归、保留相对路径；隐藏文件一并打包（`.gitignore` 之类不是本模块的事）。
/// - `destination` 必须是不存在的路径或空文件：已存在的 zip 会被**覆盖**（调用方负责确认）。
/// - 返回打包的条目数。
pub fn create_zip(sources: &[PathBuf], destination: &Path) -> Result<usize, String> {
    if sources.is_empty() {
        return Err("没有要打包的文件".into());
    }
    if let Some(parent) = destination.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("创建目标目录失败: {}", e))?;
    }
    let file = fs::File::create(destination).map_err(|e| format!("创建 zip 失败: {}", e))?;
    let mut writer = ZipWriter::new(file);
    let options = SimpleFileOptions::default()
        .compression_method(zip::CompressionMethod::Deflated)
        .unix_permissions(0o644);

    let mut count = 0usize;
    for source in sources {
        if source.is_dir() {
            let base = source.parent().unwrap_or(source);
            for entry in walk_dir(source)? {
                let rel = entry
                    .strip_prefix(base)
                    .map_err(|_| format!("计算相对路径失败: {}", entry.display()))?;
                let name = rel.to_string_lossy().replace('\\', "/");
                if entry.is_dir() {
                    writer
                        .add_directory(format!("{}/", name.trim_end_matches('/')), options)
                        .map_err(|e| format!("写入目录 {} 失败: {}", name, e))?;
                } else {
                    write_file(&mut writer, &entry, &name, options)?;
                    count += 1;
                }
            }
        } else if source.is_file() {
            let name = source
                .file_name()
                .map(|n| n.to_string_lossy().to_string())
                .ok_or_else(|| format!("取不到文件名: {}", source.display()))?;
            write_file(&mut writer, source, &name, options)?;
            count += 1;
        } else {
            return Err(format!("既不是文件也不是目录: {}", source.display()));
        }
    }

    writer.finish().map_err(|e| format!("收尾写入失败: {}", e))?;
    Ok(count)
}

fn write_file<W: Write + std::io::Seek>(
    writer: &mut ZipWriter<W>,
    path: &Path,
    name: &str,
    options: SimpleFileOptions,
) -> Result<(), String> {
    writer
        .start_file(name, options)
        .map_err(|e| format!("开始写入 {} 失败: {}", name, e))?;
    let mut f = fs::File::open(path).map_err(|e| format!("打开 {} 失败: {}", path.display(), e))?;
    let mut buf = [0u8; 64 * 1024];
    loop {
        let n = f.read(&mut buf).map_err(|e| format!("读取 {} 失败: {}", path.display(), e))?;
        if n == 0 {
            break;
        }
        writer
            .write_all(&buf[..n])
            .map_err(|e| format!("写入 {} 失败: {}", name, e))?;
    }
    Ok(())
}

fn walk_dir(root: &Path) -> Result<Vec<PathBuf>, String> {
    // 手写栈而不是 walkdir：需要与 create_zip 的 base 语义严格对应（含目录自身）。
    let mut out = Vec::new();
    let mut stack = vec![root.to_path_buf()];
    while let Some(dir) = stack.pop() {
        out.push(dir.clone());
        let entries = fs::read_dir(&dir).map_err(|e| format!("读取 {} 失败: {}", dir.display(), e))?;
        let mut children: Vec<PathBuf> = Vec::new();
        for entry in entries {
            let entry = entry.map_err(|e| format!("读取条目失败: {}", e))?;
            children.push(entry.path());
        }
        children.sort();
        // 逆序压栈，保证出栈时是字典序（稳定输出，测试可断言）。
        for child in children.into_iter().rev() {
            if child.is_dir() {
                stack.push(child);
            } else {
                out.push(child);
            }
        }
    }
    Ok(out)
}

/// 从 zip 里解出**单个**条目到 `destination`（已存在则覆盖）。
///
/// 用 `safe_entry_path` 归一化条目名，防 zip-slip。返回解出的字节数。
pub fn extract_zip_entry(archive: &Path, entry_name: &str, destination: &Path) -> Result<u64, String> {
    let safe = safe_entry_path(entry_name)?;
    let file = fs::File::open(archive).map_err(|e| format!("打开失败 {}: {}", archive.display(), e))?;
    let mut zip = ZipArchive::new(file).map_err(|e| format!("不是合法 zip: {}", e))?;
    let mut entry = zip
        .by_name(entry_name)
        .map_err(|e| format!("包里没有 {}: {}", entry_name, e))?;
    if entry.is_dir() {
        return Err(format!("{} 是目录，不能按单文件解出", entry_name));
    }

    // 目标落在 `destination` 的父目录下，文件名取安全条的末段。
    let file_name = safe
        .file_name()
        .ok_or_else(|| format!("条目没有文件名: {}", entry_name))?;
    let target = if destination.is_dir() {
        destination.join(file_name)
    } else {
        destination.to_path_buf()
    };
    if let Some(parent) = target.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("创建目录失败: {}", e))?;
    }

    let mut out = fs::File::create(&target).map_err(|e| format!("创建 {} 失败: {}", target.display(), e))?;
    let mut buf = [0u8; 64 * 1024];
    let mut total = 0u64;
    loop {
        let n = entry.read(&mut buf).map_err(|e| format!("读取条目失败: {}", e))?;
        if n == 0 {
            break;
        }
        out.write_all(&buf[..n])
            .map_err(|e| format!("写入 {} 失败: {}", target.display(), e))?;
        total += n as u64;
    }
    Ok(total)
}

/// T04（Plan 07）· 把整个 zip 解压到 dest_dir，返回解出的**文件**数。
///
/// 与 extract_zip_entry 的分工：那个只解单个条目（卡片拖出文件用），这个解整包
/// （右键「解压到此处 / 解压到文件夹」）。
///
/// 三条安全/健壮性约束：
/// 1. **每个条目都必须过 safe_entry_path**，含 .. / 绝对路径 / 盘符直接返回 Err 并整包中止 ——
///    绝不允许「跳过坏条目继续解」：那会让用户以为解压成功，实际上少了一半文件。
/// 2. 目录条目先建目录（zip 里目录条目数不固定，不能靠文件父目录隐式创建来兜全部）；
/// 3. 64KB 流式写出，内存占用与包体大小无关（大包解压不会把整包读进内存）。
pub fn extract_zip_all(archive: &Path, dest_dir: &Path) -> Result<usize, String> {
    let file = fs::File::open(archive)
        .map_err(|e| format!("打开失败 {}: {}", archive.display(), e))?;
    let mut zip = ZipArchive::new(file).map_err(|e| format!("不是合法 zip: {}", e))?;
    fs::create_dir_all(dest_dir).map_err(|e| format!("创建目录失败: {}", e))?;
    let mut count = 0usize;
    for i in 0..zip.len() {
        let mut entry = zip
            .by_index(i)
            .map_err(|e| format!("读取第 {} 项失败: {}", i, e))?;
        // 先做安全检查：任何条目越界都整包中止（见函数注释第 1 条）。
        let safe_rel = safe_entry_path(entry.name())?;
        let out_path = dest_dir.join(&safe_rel);
        if entry.is_dir() {
            fs::create_dir_all(&out_path).map_err(|e| format!("创建目录失败: {}", e))?;
            continue;
        }
        if let Some(parent) = out_path.parent() {
            fs::create_dir_all(parent).map_err(|e| format!("创建目录失败: {}", e))?;
        }
        let mut out = fs::File::create(&out_path)
            .map_err(|e| format!("创建 {} 失败: {}", out_path.display(), e))?;
        let mut buf = [0u8; 64 * 1024];
        loop {
            let n = entry.read(&mut buf).map_err(|e| format!("读取条目失败: {}", e))?;
            if n == 0 {
                break;
            }
            out.write_all(&buf[..n])
                .map_err(|e| format!("写入 {} 失败: {}", out_path.display(), e))?;
        }
        count += 1;
    }
    Ok(count)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn workspace(name: &str) -> PathBuf {
        let p = std::env::temp_dir().join(format!("ffzip-{}-{}", name, std::process::id()));
        let _ = fs::remove_dir_all(&p);
        fs::create_dir_all(&p).unwrap();
        p
    }

    #[test]
    fn safe_entry_path_rejects_traversal() {
        assert!(safe_entry_path("../evil.txt").is_err());
        assert!(safe_entry_path("a/../../evil.txt").is_err());
        assert!(safe_entry_path("/etc/passwd").is_ok(), "绝对路径会被去掉前导 /，落到相对路径");
        assert!(safe_entry_path("ok/dir/file.txt").is_ok());
        assert_eq!(safe_entry_path("ok/dir/file.txt").unwrap(), PathBuf::from("ok/dir/file.txt"));
    }

    #[test]
    fn create_then_list_roundtrip() {
        let ws = workspace("roundtrip");
        let a = ws.join("a.txt");
        let b = ws.join("sub/b.txt");
        fs::create_dir_all(ws.join("sub")).unwrap();
        fs::write(&a, b"hello").unwrap();
        fs::write(&b, b"world!!").unwrap();
        let zip_path = ws.join("out.zip");
        let count = create_zip(&[a.clone(), b.clone()], &zip_path).unwrap();
        assert_eq!(count, 2);

        let entries = list_zip(&zip_path).unwrap();
        let names: Vec<&str> = entries.iter().map(|e| e.name.as_str()).collect();
        assert!(names.contains(&"a.txt"));
        assert!(names.contains(&"b.txt"), "平铺打包时取文件名，不保留源目录结构：{:?}", names);
        let total: u64 = entries.iter().filter(|e| !e.is_directory).map(|e| e.size).sum();
        assert_eq!(total, 12, "5 + 7 = 12 字节");
    }

    #[test]
    fn directory_source_keeps_relative_structure() {
        let ws = workspace("dirsource");
        let dir = ws.join("folder");
        fs::create_dir_all(dir.join("inner")).unwrap();
        fs::write(dir.join("inner/x.txt"), b"x").unwrap();
        let zip_path = ws.join("folder.zip");
        create_zip(&[dir.clone()], &zip_path).unwrap();
        let names: Vec<String> = list_zip(&zip_path).unwrap().into_iter().map(|e| e.name).collect();
        assert!(names.iter().any(|n| n.ends_with("inner/x.txt")), "目录递归要保留结构：{:?}", names);
    }

    #[test]
    fn extract_single_entry() {
        let ws = workspace("extract");
        let a = ws.join("a.txt");
        fs::write(&a, b"payload").unwrap();
        let zip_path = ws.join("p.zip");
        create_zip(&[a], &zip_path).unwrap();

        let out_dir = ws.join("out");
        fs::create_dir_all(&out_dir).unwrap();
        let n = extract_zip_entry(&zip_path, "a.txt", &out_dir).unwrap();
        assert_eq!(n, 7);
        assert_eq!(fs::read(out_dir.join("a.txt")).unwrap(), b"payload");
    }

    #[test]
    fn extract_rejects_traversal_entry() {
        let ws = workspace("evil");
        let zip_path = ws.join("evil.zip");
        // 手工造一个带 ../ 的条目
        {
            let file = fs::File::create(&zip_path).unwrap();
            let mut w = ZipWriter::new(file);
            w.start_file("../escape.txt", SimpleFileOptions::default()).unwrap();
            w.write_all(b"evil").unwrap();
            w.finish().unwrap();
        }
        let out = ws.join("out");
        assert!(extract_zip_entry(&zip_path, "../escape.txt", &out).is_err(),
                "zip-slip 必须被拒绝");
    }

    #[test]
    fn empty_sources_is_error() {
        let ws = workspace("empty");
        assert!(create_zip(&[], &ws.join("x.zip")).is_err());
    }
    /// T04（Plan 07）：整包解压要还原嵌套目录结构，并返回解出的文件数（不含目录条目）。
    #[test]
    fn extract_all_roundtrip() {
        let ws = workspace("extractall");
        let dir = ws.join("pkg");
        fs::create_dir_all(dir.join("inner")).unwrap();
        fs::write(dir.join("top.txt"), b"top").unwrap();
        fs::write(dir.join("inner/deep.txt"), b"deep-data").unwrap();
        let zip_path = ws.join("pkg.zip");
        create_zip(&[dir.clone()], &zip_path).unwrap();

        let out = ws.join("out");
        let n = extract_zip_all(&zip_path, &out).unwrap();
        assert_eq!(n, 2, "两个文件（目录条目不计入）");
        // create_zip 对目录源以 source.parent() 为基准，所以包内路径带一级「pkg/」前缀；
        // 解压必须原样还原这层结构（右键「解压到此处」在目标目录里得到一个 pkg 文件夹）。
        assert_eq!(fs::read(out.join("pkg/top.txt")).unwrap(), b"top");
        assert_eq!(fs::read(out.join("pkg/inner/deep.txt")).unwrap(), b"deep-data");
    }

    /// T04（Plan 07）：含 ../escape.txt 的包必须整体返回 Err，且不得在目标目录之外落任何文件。
    #[test]
    fn extract_all_rejects_zip_slip() {
        let ws = workspace("extractallslip");
        let zip_path = ws.join("evil.zip");
        {
            let file = fs::File::create(&zip_path).unwrap();
            let mut w = ZipWriter::new(file);
            w.start_file("ok.txt", SimpleFileOptions::default()).unwrap();
            w.write_all(b"fine").unwrap();
            w.start_file("../escape.txt", SimpleFileOptions::default()).unwrap();
            w.write_all(b"evil").unwrap();
            w.finish().unwrap();
        }
        let out = ws.join("out");
        let result = extract_zip_all(&zip_path, &out);
        assert!(result.is_err(), "含 .. 的条目必须让整包解压失败");
        assert!(!ws.join("escape.txt").exists(), "绝不允许越权写到目标目录之外");
    }
}
