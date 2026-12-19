//! Destructive-operation regressions always use throwaway directories.
use super::{archive_ops, cow_copy, parallel_ops};
use std::fs;
use tempfile::tempdir;
#[test]
fn zip_refuses_existing_output_and_nested_output() {
    let root = tempdir().unwrap();
    let folder = root.path().join("docs");
    fs::create_dir(&folder).unwrap();
    fs::write(folder.join("a"), b"a").unwrap();
    let input = std::slice::from_ref(&folder);
    let zip = root.path().join("a.zip");
    archive_ops::create_zip(input, &zip).unwrap();
    let original = fs::read(&zip).unwrap();
    assert!(archive_ops::create_zip(input, &zip).is_err());
    assert_eq!(fs::read(&zip).unwrap(), original);
    assert!(archive_ops::create_zip(input, &folder.join("nested.zip")).is_err());
    assert!(!folder.join("nested.zip").exists());
    assert!(archive_ops::extract_zip_entry(&zip, "docs/a", &folder).is_err());
    assert_eq!(fs::read(folder.join("a")).unwrap(), b"a");
}


#[test]
fn nested_directory_and_alias_copy_leave_no_target() {
    let root = tempdir().unwrap();
    let src = root.path().join("tree");
    let inner = src.join("sub");
    fs::create_dir_all(&inner).unwrap();
    let alias = root.path().join("alias");
    std::os::unix::fs::symlink(&inner, &alias).unwrap();
    for parent in [&inner, &alias] {
        assert!(cow_copy::copy_file_cow(&src, &parent.join("nested")).is_err());
        let r = parallel_ops::parallel_copy_files(
            &[src.display().to_string()], parent.to_str().unwrap(), |_, _| {});
        assert!(r[0].1.is_err());
    }
    assert_eq!(fs::read_dir(&inner).unwrap().count(), 0);
    assert!(super::file_ops::move_file(&inner, &src).is_err());
    assert!(inner.exists());
}

#[test]
fn batch_same_name_never_loses_a_source() {
    let root = tempdir().unwrap();
    for d in ["a", "b", "out"] {
        fs::create_dir(root.path().join(d)).unwrap();
    }
    let a = root.path().join("a/report.txt");
    let b = root.path().join("b/report.txt");
    fs::write(&a, b"one").unwrap();
    fs::write(&b, b"two").unwrap();
    let srcs = [a.display().to_string(), b.display().to_string()];
    let out = root.path().join("out");
    let results = parallel_ops::parallel_move_files(&srcs, out.to_str().unwrap(), |_, _| {});
    assert!(results.iter().all(|(_, r)| r.is_err()), "two moves claimed the same destination");
    assert_eq!(fs::read(a).unwrap(), b"one");
    assert_eq!(fs::read(b).unwrap(), b"two");
    assert!(!out.join("report.txt").exists());
}

#[test]
fn directory_copy_rejects_self_even_when_empty() {
    let root = tempdir().unwrap();
    assert!(cow_copy::copy_file_cow(root.path(), root.path()).is_err());
}

#[test]
fn failed_zip_creation_preserves_previous_archive() {
    let root = tempdir().unwrap();
    let archive = root.path().join("report.zip");
    fs::write(&archive, b"previous bytes").unwrap();
    assert!(archive_ops::create_zip(&[root.path().join("missing")], &archive).is_err());
    assert_eq!(fs::read(archive).unwrap(), b"previous bytes");
}

#[test]
fn failed_zip_creation_leaves_no_placeholder() {
    let root = tempdir().unwrap();
    let archive = root.path().join("report.zip");
    assert!(archive_ops::create_zip(&[root.path().join("missing")], &archive).is_err());
    assert!(!archive.exists());
}

#[test]
fn extracting_here_preserves_existing_files() {
    let root = tempdir().unwrap();
    let one = root.path().join("one");
    let two = root.path().join("two");
    fs::write(&one, b"archive one").unwrap();
    fs::write(&two, b"archive two").unwrap();
    let archive = root.path().join("input.zip");
    archive_ops::create_zip(&[one, two], &archive).unwrap();
    let output = root.path().join("output");
    fs::create_dir(&output).unwrap();
    fs::write(output.join("two"), b"local changes").unwrap();
    let result = archive_ops::extract_zip_all(&archive, &output);
    assert_eq!(fs::read(output.join("two")).unwrap(), b"local changes");
    assert!(result.is_err());
    assert!(!output.join("one").exists());
}
