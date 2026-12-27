//! Independent FTS5 full-text content index (Wave2 T5/T6).
//!
//! Owns a *separate* SQLite database (`content_index.sqlite`) — never the
//! directory-cache DB — and exposes a cancellable, pause-aware, resumable
//! background build over a sorted walk of the filesystem, plus a one-shot
//! FTS5 content query. Design authority: `.omo/evidence/flowfinder-v074-
//! complete-fix/task-5/content-index-contract.md`.
// allow: SIZE_OK — contract §11 mandates a single-file module owning an
// indivisible state machine (schema, FTS sync, encoding, identity, state,
// checkpoint, transactions, temp-replace, dirty set, migration, corruption).

use std::collections::{HashMap, HashSet};
use std::io;
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;

use parking_lot::Mutex;
use rusqlite::{params, Connection, OptionalExtension};

use crate::core::search_engine::SearchResult;

// ── Constants ────────────────────────────────────────────────────────

/// Schema version persisted via `PRAGMA user_version`. Only ever grows;
/// migrations are additive-only (§9 of the contract).
pub const SCHEMA_VERSION: i32 = 2;

/// Maximum indexed file size (4 MiB), matching the legacy `fileContainsText`
/// cap of `4 * 1024 * 1024`.
pub const MAX_FILE_SIZE: u64 = 4 * 1024 * 1024;

/// Documents per committed batch (§10.1).
pub const BATCH_SIZE: usize = 500;

/// Lock retry window, matching `sqlite_cache::open_configured_connection`.
const BUSY_TIMEOUT: Duration = Duration::from_millis(5000);

/// Bytes sniffed for the NUL-byte binary probe (§3.3).
const SNIFF_LEN: usize = 8 * 1024;

/// Version-1 schema (§2.2). External-content FTS5 + identity table + meta.
const SCHEMA_SQL: &str = "
CREATE TABLE IF NOT EXISTS documents (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    path       TEXT    NOT NULL UNIQUE,
    mtime      INTEGER NOT NULL,
    size       INTEGER NOT NULL,
    body       TEXT    NOT NULL,
    indexed_at INTEGER NOT NULL
);
CREATE VIRTUAL TABLE IF NOT EXISTS content_fts USING fts5(
    body,
    content='documents',
    content_rowid='id'
);
CREATE TABLE IF NOT EXISTS meta (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS chunks (
    id        INTEGER PRIMARY KEY AUTOINCREMENT,
    doc_id    INTEGER NOT NULL,
    ord       INTEGER NOT NULL,
    text      TEXT    NOT NULL,
    embedding BLOB    NOT NULL,
    emb_norm  REAL    NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_chunks_doc ON chunks(doc_id);
";

/// Indexed extensions (all compared lower-case, §3.1).
const INDEXED_EXTENSIONS: &[&str] = &[
    "txt", "md", "rtf", "json", "xml", "log", "csv", "s", "h", "c", "cpp", "hpp", "py", "rs",
    "swift", "js", "ts", "mjs", "cjs", "html", "htm", "css", "yaml", "yml", "toml", "ini", "cfg",
    "conf", "plist", "sh", "zsh", "bash", "sql", "java", "kt", "go", "rb", "php", "lua", "m", "mm",
    "pl", "tex", "rst", "adoc", "org", "env", "properties", "gradle",
];

/// Extension-less known text basenames (lower-case, §3.1).
const KNOWN_TEXT_BASENAMES: &[&str] = &[
    "readme", "license", "makefile", "dockerfile", "gitignore", "gitattributes", "editorconfig",
];

// ── State machine ────────────────────────────────────────────────────

/// Content-index lifecycle status (§6).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Status {
    /// No indexed data (first launch / pre-rebuild / after clear).
    Empty = 0,
    /// Build in progress (paused builds stay here; see stats `paused`).
    Indexing = 1,
    /// Ready: queryable.
    Ready = 2,
    /// Build / init failed (generic).
    Error = 3,
    /// Build cancelled by the user; checkpoint retained.
    Cancelled = 4,
    /// Terminal: FTS5 not compiled into the SQLite build.
    Unavailable = 5,
}

impl Status {
    pub fn as_c_int(self) -> i32 {
        self as i32
    }
}

/// Build mode for `ff_content_index_start` (§8.1).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    Incremental = 0,
    Rebuild = 1,
}

impl Mode {
    pub fn from_int(v: i32) -> Option<Mode> {
        match v {
            0 => Some(Mode::Incremental),
            1 => Some(Mode::Rebuild),
            _ => None,
        }
    }
}

/// Outcome of a finished build.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BuildOutcome {
    Completed,
    Cancelled,
    Failed,
}

/// Typed error for the module.
#[derive(Debug)]
pub enum ContentIndexError {
    Sqlite(rusqlite::Error),
    Io(io::Error),
    BuildInProgress,
    Unavailable,
    NotReady,
}

impl std::fmt::Display for ContentIndexError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            ContentIndexError::Sqlite(e) => write!(f, "sqlite: {}", e),
            ContentIndexError::Io(e) => write!(f, "io: {}", e),
            ContentIndexError::BuildInProgress => write!(f, "build already in progress"),
            ContentIndexError::Unavailable => write!(f, "content search unavailable (FTS5 missing)"),
            ContentIndexError::NotReady => write!(f, "content index not ready"),
        }
    }
}

impl std::error::Error for ContentIndexError {}

impl From<rusqlite::Error> for ContentIndexError {
    fn from(e: rusqlite::Error) -> Self {
        ContentIndexError::Sqlite(e)
    }
}

impl From<io::Error> for ContentIndexError {
    fn from(e: io::Error) -> Self {
        ContentIndexError::Io(e)
    }
}

// ── Global state ─────────────────────────────────────────────────────

static STATUS: Mutex<Status> = Mutex::new(Status::Empty);
static DIRTY: std::sync::LazyLock<Mutex<HashSet<String>>> =
    std::sync::LazyLock::new(|| Mutex::new(HashSet::new()));
static ERROR_MSG: Mutex<Option<String>> = Mutex::new(None);

/// Progress / persistence snapshot exposed by `stats_json` (§7.3). Kept in
/// sync with the `meta` table so `stats` needs no DB access.
#[derive(Debug, Clone, Default)]
struct BuildState {
    paused: bool,
    processed: u64,
    total_candidates: u64,
    document_count: u64,
    checkpoint_path: Option<String>,
    last_build_at: Option<i64>,
    root_path: Option<String>,
}

static BUILD_STATE: Mutex<BuildState> = Mutex::new(BuildState {
    paused: false,
    processed: 0,
    total_candidates: 0,
    document_count: 0,
    checkpoint_path: None,
    last_build_at: None,
    root_path: None,
});

// ── Document operations ──────────────────────────────────────────────

/// A pending write to `documents` + `content_fts`.
enum DocOp {
    /// Insert or update (update = delete-then-insert, preserving FTS link).
    Upsert {
        path: String,
        mtime: i64,
        size: u64,
        body: String,
        old: Option<(i64, String)>,
    },
    /// Remove a document (file deleted).
    Delete { id: i64, body: String },
}

/// A candidate file discovered during the walk.
struct Candidate {
    path: String,
    mtime: i64,
    size: u64,
}

// ── Public API ───────────────────────────────────────────────────────

/// Initialize (or re-assert) the content index at `db_path`.
///
/// Handles FTS5 runtime detection (§2.5), corruption backup + rebuild
/// (§9.3), version migration (§9.2) and leftover temp-file cleanup
/// (§10.3). On success the status is set to `Empty`, `Ready`, or
/// `Unavailable`; a fatal failure sets `Error` and returns `Err`.
pub fn init(db_path: &str) -> Result<(), ContentIndexError> {
    cleanup_tmp_files(db_path);
    match open_and_init(db_path) {
        Ok(()) => Ok(()),
        Err(InitFailure::Corrupt) => {
            recover_corrupt(db_path)?;
            // Fresh empty DB after recovery — await a full rebuild.
            set_status(Status::Empty);
            set_error_msg(None);
            Ok(())
        }
        Err(InitFailure::Fatal(e)) => {
            set_error_msg(Some(e.to_string()));
            set_status(Status::Error);
            Err(e)
        }
    }
}

/// Current lifecycle status.
pub fn status() -> Status {
    *STATUS.lock()
}

/// Mark a path dirty (O(1), no I/O). Cleared by the next build.
pub fn mark_dirty(path: &str) {
    DIRTY.lock().insert(path.to_string());
}

/// Begin a build synchronously: validate the current status and flip to
/// `Indexing`. Returns the *prior* status so the caller (or `run_build`)
/// can branch on it (e.g. resume-from-cancelled vs fresh walk).
pub fn begin_build() -> Result<Status, ContentIndexError> {
    let mut s = STATUS.lock();
    match *s {
        Status::Unavailable => Err(ContentIndexError::Unavailable),
        Status::Indexing => Err(ContentIndexError::BuildInProgress),
        prior => {
            *s = Status::Indexing;
            Ok(prior)
        }
    }
}

/// Run a build to completion and finalize the status. `prior` is the status
/// captured by `begin_build` before it flipped to `Indexing`.
pub fn run_build(
    db_path: &str,
    root: &str,
    mode: Mode,
    prior: Status,
    cancel: &AtomicBool,
    pause: &AtomicBool,
) -> BuildOutcome {
    {
        let mut st = BUILD_STATE.lock();
        st.paused = false;
        st.processed = 0;
        st.total_candidates = 0;
        st.root_path = Some(root.to_string());
    }

    let result = match mode {
        Mode::Rebuild => rebuild(db_path, root, cancel, pause),
        Mode::Incremental => incremental(db_path, root, prior, cancel, pause),
    };

    let outcome = match result {
        Ok(BuildResult::Completed) => {
            finalize_success(db_path, root);
            set_status(Status::Ready);
            BuildOutcome::Completed
        }
        Ok(BuildResult::Cancelled) => {
            set_status(Status::Cancelled);
            BuildOutcome::Cancelled
        }
        Err(e) => {
            set_error_msg(Some(e.to_string()));
            set_status(Status::Error);
            BuildOutcome::Failed
        }
    };

    {
        let mut st = BUILD_STATE.lock();
        st.paused = false;
        st.processed = 0;
        st.total_candidates = 0;
    }
    outcome
}

/// Stats JSON (§7.3). The caller frees the returned string.
pub fn stats_json() -> String {
    let status = *STATUS.lock();
    let st = BUILD_STATE.lock().clone();
    let mut map = serde_json::Map::new();
    map.insert("status".to_string(), serde_json::json!(status.as_c_int()));
    map.insert("paused".to_string(), serde_json::json!(st.paused));
    map.insert("document_count".to_string(), serde_json::json!(st.document_count));
    map.insert("total_candidates".to_string(), serde_json::json!(st.total_candidates));
    map.insert("processed".to_string(), serde_json::json!(st.processed));
    map.insert(
        "checkpoint_path".to_string(),
        serde_json::json!(st.checkpoint_path),
    );
    map.insert("last_build_at".to_string(), serde_json::json!(st.last_build_at));
    map.insert("root_path".to_string(), serde_json::json!(st.root_path));
    if status == Status::Error {
        if let Some(e) = ERROR_MSG.lock().clone() {
            map.insert("error".to_string(), serde_json::json!(e));
        }
    }
    serde_json::Value::Object(map).to_string()
}

/// Run a content query (§2.4). Only valid when the index is `Ready` (the
/// FFI layer enforces this; callers should too). Results are delivered via
/// `cb` in rank order.
pub fn query(
    db_path: &str,
    query: &str,
    max_results: usize,
    cb: &mut dyn FnMut(SearchResult),
) -> Result<(), ContentIndexError> {
    let conn = open_configured(db_path)?;
    let mut stmt = conn.prepare(
        "SELECT d.path, d.mtime, d.size
         FROM content_fts
         JOIN documents d ON d.id = content_fts.rowid
         WHERE content_fts MATCH ?1
         ORDER BY rank
         LIMIT ?2",
    )?;
    let rows = stmt.query_map(params![query, max_results as i64], |r| {
        Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?, r.get::<_, i64>(2)?))
    })?;
    for row in rows {
        let (path, mtime, size) = row?;
        let name = Path::new(&path)
            .file_name()
            .map(|s| s.to_string_lossy().to_string())
            .unwrap_or_default();
        cb(SearchResult {
            path,
            name,
            size: size as u64,
            modified: mtime,
            is_dir: false,
        });
    }
    Ok(())
}

// ── Hybrid retrieval: local chunk embeddings (§4.2) ─────────────────

/// Dimensionality of the deterministic local embedding (hashing trick).
pub const EMBED_DIM: usize = 128;

/// Characters per chunk (§4.2: 512 chars, 64 overlap).
pub const CHUNK_CHARS: usize = 512;

/// Overlap between adjacent chunks, in characters.
pub const CHUNK_OVERLAP: usize = 64;

/// Per-document chunk cap. 32 chunks × 128 dims × 4B = 16 KiB of vector
/// storage per document, keeping peak memory far below the 650 MB budget
/// in the architecture document (§6.1 item 4).
pub const MAX_CHUNKS_PER_DOC: usize = 32;

/// RRF constant (§4.2): contribution = 1 / (RRF_K + rank).
const RRF_K: f32 = 60.0;

/// Characters of chunk text returned as the hit snippet.
const SNIPPET_CHARS: usize = 160;

/// One embedded chunk of a document, persisted in `chunks` (schema v2).
#[derive(Debug, Clone)]
pub struct EmbeddedChunk {
    pub ord: u16,
    pub text: String,
    pub vector: Vec<f32>,
}

/// A fused hybrid-search hit: lexical (FTS5) + vector (cosine) via RRF.
#[derive(Debug, Clone)]
pub struct HybridHit {
    pub path: String,
    pub name: String,
    pub size: u64,
    pub modified: i64,
    /// Fused RRF score (higher is better).
    pub score: f32,
    /// 0-based lexical rank, or `None` when only the vector arm matched.
    pub lexical_rank: Option<usize>,
    /// Best cosine similarity across the document chunks (0.0 when absent).
    pub vector_score: f32,
    /// Leading text of the best-matching chunk (or the document head).
    pub snippet: String,
}

fn is_cjk(c: char) -> bool {
    matches!(c as u32, 0x3400..=0x4DBF | 0x4E00..=0x9FFF | 0xF900..=0xFAFF)
}

/// FNV-1a 64-bit. Deterministic across runs and platforms, so an index
/// built today keeps matching queries issued by any later build.
fn fnv1a(token: &str) -> u64 {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in token.as_bytes() {
        h ^= *b as u64;
        h = h.wrapping_mul(0x0000_0100_0000_01b3);
    }
    h
}

fn flush_word(word: &str, out: &mut Vec<String>) {
    if word.is_empty() {
        return;
    }
    if word.chars().any(is_cjk) {
        let chars: Vec<char> = word.chars().collect();
        for c in &chars {
            out.push(c.to_string());
        }
        for pair in chars.windows(2) {
            out.push(pair.iter().collect::<String>());
        }
    }
    out.push(word.to_string());
}

/// Tokenize for the hashing embedder: alphanumeric runs (lower-cased) plus
/// single characters and adjacent bigrams inside CJK runs, so partial
/// Chinese queries still match.
fn tokenize_for_embedding(text: &str) -> Vec<String> {
    let lower = text.to_lowercase();
    let mut out: Vec<String> = Vec::new();
    let mut buf = String::new();
    for ch in lower.chars() {
        if ch.is_alphanumeric() || ch == '_' {
            buf.push(ch);
        } else {
            flush_word(&buf, &mut out);
            buf.clear();
        }
    }
    flush_word(&buf, &mut out);
    out
}

fn l2_normalize(v: &mut [f32]) {
    let norm = v.iter().map(|x| x * x).sum::<f32>().sqrt();
    if norm > f32::EPSILON {
        for x in v.iter_mut() {
            *x /= norm;
        }
    }
}

/// Deterministic offline embedding: hashed bag of tokens with sublinear term
/// frequency, signed to halve collision bias, then L2-normalized. No model
/// file, no network, no allocation beyond `EMBED_DIM` floats — this is what
/// keeps the index usable with the machine offline.
pub fn embed_text(text: &str) -> Vec<f32> {
    let mut counts: HashMap<u64, f32> = HashMap::new();
    for token in tokenize_for_embedding(text) {
        *counts.entry(fnv1a(&token)).or_insert(0.0) += 1.0;
    }
    let mut v = vec![0f32; EMBED_DIM];
    for (hash, count) in counts {
        let idx = (hash % EMBED_DIM as u64) as usize;
        let sign = if (hash >> 63) & 1 == 1 { -1.0f32 } else { 1.0f32 };
        v[idx] += sign * (1.0 + count.ln());
    }
    l2_normalize(&mut v);
    v
}

/// Cosine similarity of two vectors (normalized ones give the dot product).
pub fn cosine(a: &[f32], b: &[f32]) -> f32 {
    let n = a.len().min(b.len());
    a[..n].iter().zip(b[..n].iter()).map(|(x, y)| x * y).sum()
}

/// Split a document body into overlapping chunks (§4.2: 512 / 64), capped at
/// `MAX_CHUNKS_PER_DOC`. Blank bodies yield no chunks.
pub fn chunk_body(body: &str) -> Vec<String> {
    let chars: Vec<char> = body.chars().collect();
    if chars.is_empty() {
        return Vec::new();
    }
    if chars.len() <= CHUNK_CHARS {
        return vec![body.to_string()];
    }
    let step = CHUNK_CHARS - CHUNK_OVERLAP;
    let mut out: Vec<String> = Vec::new();
    let mut start = 0usize;
    while start < chars.len() && out.len() < MAX_CHUNKS_PER_DOC {
        let end = (start + CHUNK_CHARS).min(chars.len());
        out.push(chars[start..end].iter().collect::<String>());
        if end == chars.len() {
            break;
        }
        start += step;
    }
    out
}

/// Build the embeddings persisted alongside a document.
pub fn embed_chunks(body: &str) -> Vec<EmbeddedChunk> {
    chunk_body(body)
        .into_iter()
        .enumerate()
        .map(|(i, text)| {
            let vector = embed_text(&text);
            EmbeddedChunk {
                ord: i as u16,
                text,
                vector,
            }
        })
        .collect()
}

fn encode_vector(v: &[f32]) -> Vec<u8> {
    let mut bytes = Vec::with_capacity(v.len() * 4);
    for x in v {
        bytes.extend_from_slice(&x.to_le_bytes());
    }
    bytes
}

fn decode_vector(bytes: &[u8]) -> Vec<f32> {
    bytes
        .chunks_exact(4)
        .map(|c| f32::from_le_bytes([c[0], c[1], c[2], c[3]]))
        .collect()
}

fn snippet_of(text: &str) -> String {
    text.chars().take(SNIPPET_CHARS).collect::<String>().replace('\n', " ")
}

/// Persist one document's chunks, replacing any earlier rows.
pub fn replace_chunks(
    conn: &Connection,
    doc_id: i64,
    chunks: &[EmbeddedChunk],
) -> Result<(), ContentIndexError> {
    conn.execute("DELETE FROM chunks WHERE doc_id = ?1", params![doc_id])?;
    for chunk in chunks {
        let blob = encode_vector(&chunk.vector);
        let norm = (chunk.vector.iter().map(|x| x * x).sum::<f32>()).sqrt();
        conn.execute(
            "INSERT INTO chunks(doc_id, ord, text, embedding, emb_norm)
             VALUES(?1, ?2, ?3, ?4, ?5)",
            params![doc_id, chunk.ord as i64, &chunk.text, blob, norm as f64],
        )?;
    }
    Ok(())
}

/// Fuse FTS5 lexical recall with local vector cosine via Reciprocal Rank
/// Fusion (§4.2). Fully offline; never opens a socket.
///
/// `cb` receives hits in descending fused score, capped at `max_results`.
/// Chunk vectors are streamed one row at a time, so peak memory stays
/// bounded by one embedding plus the result set.
pub fn hybrid_query(
    db_path: &str,
    query: &str,
    max_results: usize,
    cb: &mut dyn FnMut(HybridHit),
) -> Result<(), ContentIndexError> {
    let cap = if max_results == 0 { 500 } else { max_results };
    let conn = open_configured(db_path)?;
    let trimmed = query.trim();

    // Arm 1 — lexical (FTS5 MATCH, rank order).
    let mut lexical: Vec<String> = Vec::new();
    if !trimmed.is_empty() {
        if let Ok(mut stmt) = conn.prepare(
            "SELECT d.path FROM content_fts JOIN documents d ON d.id = content_fts.rowid
             WHERE content_fts MATCH ?1 ORDER BY rank LIMIT ?2",
        ) {
            if let Ok(rows) = stmt.query_map(params![trimmed, cap as i64], |r| r.get::<_, String>(0)) {
                lexical.extend(rows.flatten());
            }
        }
    }

    // Arm 2 — vector (cosine over stored chunk embeddings).
    let qvec = embed_text(trimmed);
    let mut best: HashMap<String, (f32, String)> = HashMap::new();
    if qvec.iter().any(|x| *x != 0.0) {
        if let Ok(mut stmt) = conn.prepare(
            "SELECT d.path, c.text, c.embedding FROM chunks c
             JOIN documents d ON d.id = c.doc_id",
        ) {
            if let Ok(rows) = stmt.query_map([], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, Vec<u8>>(2)?,
                ))
            }) {
                for (path, text, blob) in rows.flatten() {
                    let score = cosine(&qvec, &decode_vector(&blob));
                    let slot = best.entry(path).or_insert((f32::MIN, String::new()));
                    if score > slot.0 {
                        *slot = (score, text);
                    }
                }
            }
        }
    }
    let mut vector_ranked: Vec<(String, f32, String)> = best
        .into_iter()
        .filter(|(_, (s, _))| *s > 0.0)
        .map(|(p, (s, t))| (p, s, t))
        .collect();
    vector_ranked.sort_by(|a, b| b.1.partial_cmp(&a.1).unwrap_or(std::cmp::Ordering::Equal));
    vector_ranked.truncate(cap.saturating_mul(4));

    // Fusion — Reciprocal Rank Fusion.
    let mut fused: HashMap<String, f32> = HashMap::new();
    let mut lex_rank: HashMap<String, usize> = HashMap::new();
    for (i, p) in lexical.iter().enumerate() {
        *fused.entry(p.clone()).or_insert(0.0) += 1.0 / (RRF_K + i as f32 + 1.0);
        lex_rank.entry(p.clone()).or_insert(i);
    }
    for (i, (p, _, _)) in vector_ranked.iter().enumerate() {
        *fused.entry(p.clone()).or_insert(0.0) += 1.0 / (RRF_K + i as f32 + 1.0);
    }
    let mut ordered: Vec<(String, f32)> = fused.into_iter().collect();
    ordered.sort_by(|a, b| b.1.partial_cmp(&a.1).unwrap_or(std::cmp::Ordering::Equal));
    ordered.truncate(cap);

    let mut vec_score: HashMap<String, (f32, String)> = HashMap::new();
    for (p, s, t) in vector_ranked {
        vec_score.insert(p, (s, t));
    }

    for (path, score) in ordered {
        let meta = conn
            .query_row(
                "SELECT size, mtime, body FROM documents WHERE path = ?1",
                params![&path],
                |r| Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?, r.get::<_, String>(2)?)),
            )
            .optional()?;
        let Some((size, modified, body)) = meta else {
            continue;
        };
        let name = Path::new(&path)
            .file_name()
            .map(|s| s.to_string_lossy().to_string())
            .unwrap_or_default();
        let (vector_score, snippet) = match vec_score.remove(&path) {
            Some((s, t)) => (s, snippet_of(&t)),
            None => (0.0, snippet_of(&body)),
        };
        let lexical_rank = lex_rank.get(&path).copied();
        cb(HybridHit {
            path,
            name,
            size: size as u64,
            modified,
            score,
            lexical_rank,
            vector_score,
            snippet,
        });
    }
    Ok(())
}

// ── Init internals ───────────────────────────────────────────────────

enum InitFailure {
    Corrupt,
    Fatal(ContentIndexError),
}

fn open_and_init(db_path: &str) -> Result<(), InitFailure> {
    let conn = open_configured(db_path).map_err(|e| {
        if is_corruption(&e) {
            InitFailure::Corrupt
        } else {
            InitFailure::Fatal(e)
        }
    })?;

    // FTS5 runtime detection (§2.5): terminal `unavailable` if missing.
    if !has_fts5(&conn).map_err(InitFailure::Fatal)? {
        set_status(Status::Unavailable);
        set_error_msg(None);
        return Ok(());
    }

    let version = read_user_version(&conn).map_err(|_| InitFailure::Corrupt)?;

    if version > SCHEMA_VERSION {
        // Future version written by newer code: leave the DB untouched
        // (§9.2) and only report readiness from the surviving columns.
        let count = doc_count(&conn).unwrap_or(0);
        set_status(if count > 0 { Status::Ready } else { Status::Empty });
        set_error_msg(None);
        load_build_state(&conn);
        return Ok(());
    }

    if !integrity_ok(&conn) {
        return Err(InitFailure::Corrupt);
    }

    // version 0 (fresh) or 1 (current): create idempotently, stamp version.
    create_schema(&conn).map_err(InitFailure::Fatal)?;
    let count = doc_count(&conn).unwrap_or(0);
    set_status(if count > 0 { Status::Ready } else { Status::Empty });
    set_error_msg(None);
    load_build_state(&conn);
    Ok(())
}

/// Open a connection with WAL + busy_timeout (§10.2).
fn open_configured(db_path: &str) -> Result<Connection, ContentIndexError> {
    let conn = Connection::open(db_path)?;
    conn.busy_timeout(BUSY_TIMEOUT)?;
    let _ = conn.query_row("PRAGMA journal_mode=WAL", [], |r| r.get::<_, String>(0));
    Ok(conn)
}

fn create_schema(conn: &Connection) -> Result<(), ContentIndexError> {
    conn.execute_batch(SCHEMA_SQL)?;
    conn.execute_batch(&format!("PRAGMA user_version = {};", SCHEMA_VERSION))?;
    Ok(())
}

fn has_fts5(conn: &Connection) -> Result<bool, ContentIndexError> {
    let mut stmt = conn.prepare("PRAGMA compile_options")?;
    let mut rows = stmt.query([])?;
    while let Some(row) = rows.next()? {
        let opt: String = row.get(0)?;
        if opt == "ENABLE_FTS5" {
            return Ok(true);
        }
    }
    Ok(false)
}

fn integrity_ok(conn: &Connection) -> bool {
    conn.query_row("PRAGMA integrity_check", [], |r| r.get::<_, String>(0))
        .map(|s| s == "ok")
        .unwrap_or(false)
}

fn read_user_version(conn: &Connection) -> Result<i32, ContentIndexError> {
    Ok(conn.query_row("PRAGMA user_version", [], |r| r.get(0))?)
}

fn doc_count(conn: &Connection) -> Result<u64, ContentIndexError> {
    Ok(conn.query_row("SELECT COUNT(*) FROM documents", [], |r| r.get::<_, i64>(0))? as u64)
}

fn is_corruption(e: &ContentIndexError) -> bool {
    match e {
        ContentIndexError::Sqlite(rusqlite::Error::SqliteFailure(ffi, _)) => matches!(
            ffi.code,
            rusqlite::ErrorCode::NotADatabase | rusqlite::ErrorCode::DatabaseCorrupt
        ),
        _ => false,
    }
}

/// Backup the corrupt DB and recreate a fresh schema at the same path (§9.3).
fn recover_corrupt(db_path: &str) -> Result<(), ContentIndexError> {
    let path = Path::new(db_path);
    if path.exists() {
        let backup = format!("{}.corrupt-{}", db_path, chrono::Utc::now().timestamp());
        std::fs::rename(db_path, &backup)?;
        // Stale WAL/SHM sidecars reference the old main file.
        let _ = std::fs::remove_file(format!("{}-wal", db_path));
        let _ = std::fs::remove_file(format!("{}-shm", db_path));
    }
    let conn = open_configured(db_path)?;
    create_schema(&conn)?;
    Ok(())
}

/// Remove leftover `*.tmp-*` files from a previous crashed build (§10.3).
fn cleanup_tmp_files(db_path: &str) {
    let path = Path::new(db_path);
    let fname = path
        .file_name()
        .map(|f| f.to_string_lossy().to_string())
        .unwrap_or_default();
    let prefix = format!("{}.tmp-", fname);
    if let Some(dir) = path.parent() {
        if let Ok(entries) = std::fs::read_dir(dir) {
            for e in entries.flatten() {
                if e.file_name().to_string_lossy().starts_with(&prefix) {
                    let _ = std::fs::remove_file(e.path());
                }
            }
        }
    }
}

fn tmp_path(db_path: &str) -> String {
    format!("{}.tmp-{}", db_path, std::process::id())
}

fn load_build_state(conn: &Connection) {
    let mut st = BUILD_STATE.lock();
    st.document_count = read_meta(conn, "document_count")
        .ok()
        .flatten()
        .and_then(|v| v.parse::<u64>().ok())
        .unwrap_or(0);
    st.checkpoint_path = read_meta(conn, "checkpoint_path").ok().flatten();
    st.last_build_at = read_meta(conn, "last_build_at")
        .ok()
        .flatten()
        .and_then(|v| v.parse::<i64>().ok());
    st.root_path = read_meta(conn, "root_path").ok().flatten();
}

fn read_meta(conn: &Connection, key: &str) -> Result<Option<String>, ContentIndexError> {
    Ok(conn
        .query_row("SELECT value FROM meta WHERE key = ?1", params![key], |r| {
            r.get::<_, String>(0)
        })
        .optional()?)
}

fn upsert_meta(conn: &Connection, key: &str, value: &str) -> Result<(), ContentIndexError> {
    conn.execute(
        "INSERT INTO meta(key, value) VALUES(?1, ?2)
         ON CONFLICT(key) DO UPDATE SET value = excluded.value",
        params![key, value],
    )?;
    Ok(())
}

// ── Build internals ──────────────────────────────────────────────────

enum BuildResult {
    Completed,
    Cancelled,
}

/// Full rebuild: temp DB + atomic rename (§10.3).
fn rebuild(
    db_path: &str,
    root: &str,
    cancel: &AtomicBool,
    pause: &AtomicBool,
) -> Result<BuildResult, ContentIndexError> {
    ensure_root_dir(root)?;
    let tmp = tmp_path(db_path);
    let _ = std::fs::remove_file(&tmp);
    let mut conn = open_configured(&tmp)?;
    create_schema(&conn)?;
    BUILD_STATE.lock().document_count = 0;

    let result = index_tree(&mut conn, root, cancel, pause, None);

    match result {
        Ok(BuildResult::Completed) => {
            drop(conn);
            std::fs::rename(&tmp, db_path)?;
            Ok(BuildResult::Completed)
        }
        Ok(BuildResult::Cancelled) => {
            drop(conn);
            // Delete the temp file; the live DB stays at the old version
            // (§10.3).
            let _ = std::fs::remove_file(&tmp);
            Ok(BuildResult::Cancelled)
        }
        Err(e) => {
            drop(conn);
            let _ = std::fs::remove_file(&tmp);
            Err(e)
        }
    }
}

/// Incremental / resume / degrade build on the live DB (§5.3, §5.4, §7.2).
fn incremental(
    db_path: &str,
    root: &str,
    prior: Status,
    cancel: &AtomicBool,
    pause: &AtomicBool,
) -> Result<BuildResult, ContentIndexError> {
    let dirty: Vec<String> = DIRTY.lock().drain().collect();

    match prior {
        Status::Cancelled => {
            // Resume from the checkpoint cursor on the live DB (§7.2).
            ensure_root_dir(root)?;
            let mut conn = open_configured(db_path)?;
            BUILD_STATE.lock().document_count = doc_count(&conn)?;
            let checkpoint = read_meta(&conn, "checkpoint_path")?.and_then(|v| {
                if v.is_empty() {
                    None
                } else {
                    Some(v)
                }
            });
            index_tree(&mut conn, root, cancel, pause, checkpoint.as_deref())
        }
        Status::Ready | Status::Empty if !dirty.is_empty() => {
            // Process only the dirty paths (§5.3).
            let mut conn = open_configured(db_path)?;
            BUILD_STATE.lock().document_count = doc_count(&conn)?;
            process_dirty(&mut conn, &dirty, cancel, pause)
        }
        Status::Ready => {
            // Already complete. Without an active watcher we cannot know what
            // changed, so degrade to a full rebuild (§5.4); otherwise no-op.
            if watcher_active() {
                Ok(BuildResult::Completed)
            } else {
                rebuild(db_path, root, cancel, pause)
            }
        }
        Status::Empty => {
            // First build: full walk on the live DB (cancellable, resumable).
            ensure_root_dir(root)?;
            let mut conn = open_configured(db_path)?;
            BUILD_STATE.lock().document_count = doc_count(&conn)?;
            index_tree(&mut conn, root, cancel, pause, None)
        }
        Status::Error => {
            // Retry (§6.1): a fresh temp DB naturally recovers corruption.
            rebuild(db_path, root, cancel, pause)
        }
        Status::Indexing | Status::Unavailable => {
            // Unreachable: begin_build rejects these before run_build.
            Ok(BuildResult::Completed)
        }
    }
}

/// Sort-canonical walk + batched, checkpointed indexing (§7.2, §10.1).
fn index_tree(
    conn: &mut Connection,
    root: &str,
    cancel: &AtomicBool,
    pause: &AtomicBool,
    skip_up_to: Option<&str>,
) -> Result<BuildResult, ContentIndexError> {
    let mut candidates = collect_candidates(root);
    candidates.sort_by(|a, b| a.path.cmp(&b.path));
    BUILD_STATE.lock().total_candidates = candidates.len() as u64;

    let mut batch: Vec<DocOp> = Vec::new();
    let mut processed = 0u64;
    let mut last_path: Option<String> = None;

    for cand in &candidates {
        // Skip files already committed at-or-before the checkpoint (§7.2).
        if skip_up_to.is_some_and(|ck| cand.path.as_str() <= ck) {
            processed += 1;
            BUILD_STATE.lock().processed = processed;
            continue;
        }

        pause_wait(cancel, pause);

        if cancel.load(Ordering::Relaxed) {
            if !batch.is_empty() {
                let cp = last_path.clone().unwrap_or_else(|| cand.path.clone());
                commit_docs(conn, &batch, &cp)?;
            }
            return Ok(BuildResult::Cancelled);
        }

        if let Some(op) = prepare_doc(conn, &cand.path, cand.mtime, cand.size, false)? {
            batch.push(op);
        }
        processed += 1;
        last_path = Some(cand.path.clone());
        BUILD_STATE.lock().processed = processed;

        // Cooperative cancel between files and before the batch commit (§7.1).
        if cancel.load(Ordering::Relaxed) {
            if !batch.is_empty() {
                commit_docs(conn, &batch, &cand.path)?;
            }
            return Ok(BuildResult::Cancelled);
        }

        if batch.len() >= BATCH_SIZE {
            commit_docs(conn, &batch, &cand.path)?;
            batch.clear();
        }
    }

    if !batch.is_empty() {
        let cp = last_path.unwrap_or_default();
        commit_docs(conn, &batch, &cp)?;
    }

    Ok(BuildResult::Completed)
}

/// Incremental dirty-path processing on the live DB (§5.3, §10.4).
fn process_dirty(
    conn: &mut Connection,
    dirty: &[String],
    cancel: &AtomicBool,
    pause: &AtomicBool,
) -> Result<BuildResult, ContentIndexError> {
    BUILD_STATE.lock().total_candidates = dirty.len() as u64;
    let mut ops: Vec<DocOp> = Vec::new();
    let mut processed = 0u64;

    for path in dirty {
        pause_wait(cancel, pause);
        if cancel.load(Ordering::Relaxed) {
            if !ops.is_empty() {
                commit_docs(conn, &ops, path)?;
            }
            return Ok(BuildResult::Cancelled);
        }

        match std::fs::metadata(path) {
            Ok(m) if m.is_file() => {
                let mtime = mtime_secs(&m);
                let size = m.len();
                if size <= MAX_FILE_SIZE && is_indexable_path(path) {
                    // An explicit filesystem notification overrides the coarse mtime/size shortcut.
                    if let Some(op) = prepare_doc(conn, path, mtime, size, true)? {
                        ops.push(op);
                    }
                } else if let Some((id, body)) = existing_doc(conn, path)? {
                    // File became non-indexable (oversize/binary/other ext):
                    // drop its stale entry.
                    ops.push(DocOp::Delete { id, body });
                }
            }
            Ok(_) => {
                // Directory or symlink: nothing to index.
            }
            Err(e) if e.kind() == io::ErrorKind::NotFound => {
                if let Some((id, body)) = existing_doc(conn, path)? {
                    ops.push(DocOp::Delete { id, body });
                }
            }
            Err(_) => {
                // Unreadable: skip, don't fail the whole build (§12).
            }
        }

        processed += 1;
        BUILD_STATE.lock().processed = processed;

        if cancel.load(Ordering::Relaxed) {
            if !ops.is_empty() {
                commit_docs(conn, &ops, path)?;
            }
            return Ok(BuildResult::Cancelled);
        }

        if ops.len() >= BATCH_SIZE {
            commit_docs(conn, &ops, path)?;
            ops.clear();
        }
    }

    if !ops.is_empty() {
        let last = dirty.last().cloned().unwrap_or_default();
        commit_docs(conn, &ops, &last)?;
    }

    Ok(BuildResult::Completed)
}

/// Identity check (§4) + body extraction. Returns the write op, or `None`
/// when the file is up-to-date or unreadable (skip).
fn prepare_doc(
    conn: &Connection,
    path: &str,
    mtime: i64,
    size: u64,
    explicitly_dirty: bool,
) -> Result<Option<DocOp>, ContentIndexError> {
    let existing = conn
        .query_row(
            "SELECT id, mtime, size, body FROM documents WHERE path = ?1",
            params![path],
            |r| {
                Ok((
                    r.get::<_, i64>(0)?,
                    r.get::<_, i64>(1)?,
                    r.get::<_, i64>(2)?,
                    r.get::<_, String>(3)?,
                ))
            },
        )
        .optional()?;

    match existing {
        Some((id, dm, ds, body)) if !explicitly_dirty && dm == mtime && ds == size as i64 => {
            // Up-to-date text, but an index built by schema v1 has no vectors
            // for this document. Re-emit it so the vector arm gets populated
            // without forcing a full rebuild on upgrade (§9 additive migration).
            let chunk_count: i64 =
                conn.query_row("SELECT COUNT(*) FROM chunks WHERE doc_id = ?1", params![id], |r| r.get(0))?;
            if chunk_count > 0 || body.trim().is_empty() {
                return Ok(None);
            }
            Ok(Some(DocOp::Upsert {
                path: path.to_string(),
                mtime,
                size,
                body,
                old: Some((id, String::new())),
            }))
        }
        Some((id, _, _, body)) => Ok(read_body(path, size).map(|new_body| DocOp::Upsert {
            path: path.to_string(),
            mtime,
            size,
            body: new_body,
            old: Some((id, body)),
        })),
        None => Ok(read_body(path, size).map(|new_body| DocOp::Upsert {
            path: path.to_string(),
            mtime,
            size,
            body: new_body,
            old: None,
        })),
    }
}

fn existing_doc(conn: &Connection, path: &str) -> Result<Option<(i64, String)>, ContentIndexError> {
    Ok(conn
        .query_row(
            "SELECT id, body FROM documents WHERE path = ?1",
            params![path],
            |r| Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?)),
        )
        .optional()?)
}

/// Commit a batch in one transaction, keeping `documents` + `content_fts`
/// in sync (§2.3) and advancing `checkpoint_path` (§10.1).
fn commit_docs(
    conn: &mut Connection,
    ops: &[DocOp],
    checkpoint: &str,
) -> Result<(), ContentIndexError> {
    let tx = conn.transaction()?;
    let mut delta: i64 = 0;

    for op in ops {
        match op {
            DocOp::Upsert {
                path,
                mtime,
                size,
                body,
                old,
            } => {
                if let Some((id, old_body)) = old {
                    tx.execute(
                        "INSERT INTO content_fts(content_fts, rowid, body) VALUES('delete', ?1, ?2)",
                        params![id, old_body],
                    )?;
                    // The replacement gets a new AUTOINCREMENT id, so replace_chunks
                    // on that id cannot remove the previous document's rows.
                    tx.execute("DELETE FROM chunks WHERE doc_id = ?1", params![id])?;
                    tx.execute("DELETE FROM documents WHERE id = ?1", params![id])?;
                } else {
                    delta += 1;
                }
                tx.execute(
                    "INSERT INTO documents(path, mtime, size, body, indexed_at) VALUES(?1, ?2, ?3, ?4, ?5)",
                    params![path, mtime, *size as i64, body, chrono::Utc::now().timestamp()],
                )?;
                let id = tx.last_insert_rowid();
                tx.execute(
                    "INSERT INTO content_fts(rowid, body) VALUES(?1, ?2)",
                    params![id, body],
                )?;
                // Schema v2: keep the vector arm in step with the lexical arm.
                // Embedding is deterministic and pure-local, so this stays
                // offline and costs one hash pass per chunk.
                let chunks = embed_chunks(body);
                replace_chunks(&tx, id, &chunks)?;
            }
            DocOp::Delete { id, body } => {
                tx.execute(
                    "INSERT INTO content_fts(content_fts, rowid, body) VALUES('delete', ?1, ?2)",
                    params![id, body],
                )?;
                tx.execute("DELETE FROM chunks WHERE doc_id = ?1", params![id])?;
                tx.execute("DELETE FROM documents WHERE id = ?1", params![id])?;
                delta -= 1;
            }
        }
    }

    tx.execute(
        "INSERT INTO meta(key, value) VALUES('checkpoint_path', ?1)
         ON CONFLICT(key) DO UPDATE SET value = excluded.value",
        params![checkpoint],
    )?;

    tx.commit()?;

    let mut st = BUILD_STATE.lock();
    st.document_count = (st.document_count as i64 + delta).max(0) as u64;
    st.checkpoint_path = Some(checkpoint.to_string());
    drop(st);
    Ok(())
}

/// Persist the final build snapshot into `meta` (§7.3).
fn finalize_success(db_path: &str, root: &str) {
    if let Ok(conn) = open_configured(db_path) {
        let now = chrono::Utc::now().timestamp();
        let _ = upsert_meta(&conn, "last_build_at", &now.to_string());
        let _ = upsert_meta(
            &conn,
            "document_count",
            &BUILD_STATE.lock().document_count.to_string(),
        );
        let _ = upsert_meta(&conn, "root_path", root);
    }
    let mut st = BUILD_STATE.lock();
    st.last_build_at = Some(chrono::Utc::now().timestamp());
    st.root_path = Some(root.to_string());
    drop(st);
}

fn ensure_root_dir(root: &str) -> Result<(), ContentIndexError> {
    match std::fs::metadata(root) {
        Ok(m) if m.is_dir() => Ok(()),
        Ok(_) => Err(ContentIndexError::Io(io::Error::new(
            io::ErrorKind::InvalidInput,
            "root is not a directory",
        ))),
        Err(e) => Err(ContentIndexError::Io(e)),
    }
}

fn watcher_active() -> bool {
    crate::core::fsevents::status() == crate::core::fsevents::WatcherStatus::Active
}

/// Block while the pause flag is set (checked at batch boundaries §6.3).
/// Breaks early if cancelled while paused so the caller's cancel check runs.
fn pause_wait(cancel: &AtomicBool, pause: &AtomicBool) {
    while pause.load(Ordering::Relaxed) {
        BUILD_STATE.lock().paused = true;
        std::thread::sleep(Duration::from_millis(10));
        if cancel.load(Ordering::Relaxed) {
            break;
        }
    }
    BUILD_STATE.lock().paused = false;
}

// ── Walk & candidates ────────────────────────────────────────────────

fn collect_candidates(root: &str) -> Vec<Candidate> {
    let mut out = Vec::new();
    // jwalk：索引构建要遍历整个根目录并逐文件 stat，是这里最热的一段。
    // follow_links(false) 与 skip_hidden(false) 保持旧行为（隐藏文件由下面
    // 的 `starts_with('.')` 判断显式跳过，不能交给遍历器静默丢弃）。
    for entry in jwalk::WalkDir::new(root)
        .follow_links(false)
        .skip_hidden(false)
        .into_iter()
        .filter_map(|e| e.ok())
    {
        let ft = entry.file_type();
        if !ft.is_file() || ft.is_symlink() {
            continue;
        }
        if entry.file_name().to_string_lossy().starts_with('.') {
            continue;
        }
        let path = entry.path().to_string_lossy().to_string();
        if crate::core::utils::is_system_protected_path(&path) {
            continue;
        }
        if !is_indexable_path(&path) {
            continue;
        }
        let meta = match entry.metadata() {
            Ok(m) => m,
            Err(_) => continue,
        };
        let size = meta.len();
        if size > MAX_FILE_SIZE {
            continue;
        }
        out.push(Candidate {
            path,
            mtime: mtime_secs(&meta),
            size,
        });
    }
    out
}

fn mtime_secs(m: &std::fs::Metadata) -> i64 {
    m.modified()
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

/// Extension allowlist + known basenames (§3.1), all lower-case.
fn is_indexable_path(path: &str) -> bool {
    let p = Path::new(path);
    let name = p
        .file_name()
        .map(|s| s.to_string_lossy().to_lowercase())
        .unwrap_or_default();
    if KNOWN_TEXT_BASENAMES.contains(&name.as_str()) {
        return true;
    }
    match p.extension() {
        Some(ext) => INDEXED_EXTENSIONS.contains(&ext.to_string_lossy().to_lowercase().as_str()),
        None => false,
    }
}

// ── Body extraction & decoding ───────────────────────────────────────

/// Read + decode a candidate file's body, or `None` when it is binary
/// (NUL byte in the first 8 KiB §3.3) or unreadable.
fn read_body(path: &str, size: u64) -> Option<String> {
    if size > MAX_FILE_SIZE {
        return None;
    }
    let bytes = std::fs::read(path).ok()?;
    // Check the BOM before interpreting zero bytes as a binary signature.
    let little = bytes.starts_with(&[0xff, 0xfe]);
    if little || bytes.starts_with(&[0xfe, 0xff]) {
        if bytes.len() % 2 != 0 {
            return None;
        }
        let units = bytes[2..].chunks_exact(2).map(|pair| {
            let raw = [pair[0], pair[1]];
            if little { u16::from_le_bytes(raw) } else { u16::from_be_bytes(raw) }
        });
        let text: String = char::decode_utf16(units).collect::<Result<_, _>>().ok()?;
        return (!text.contains('\0')).then_some(text);
    }
    let sniff_len = bytes.len().min(SNIFF_LEN);
    if bytes[..sniff_len].contains(&0u8) {
        return None;
    }
    Some(decode_text(&bytes))
}

/// Encoding probe order (§3.4): BOM → UTF-8 strict → UTF-16 (BOM only) →
/// Latin-1 fallback. Never panics.
fn decode_text(bytes: &[u8]) -> String {
    if bytes.starts_with(&[0xEF, 0xBB, 0xBF]) {
        return decode_utf8_or_latin1(&bytes[3..]);
    }
    if bytes.starts_with(&[0xFF, 0xFE]) {
        return decode_utf16_le(&bytes[2..]);
    }
    if bytes.starts_with(&[0xFE, 0xFF]) {
        return decode_utf16_be(&bytes[2..]);
    }
    decode_utf8_or_latin1(bytes)
}

fn decode_utf8_or_latin1(bytes: &[u8]) -> String {
    match std::str::from_utf8(bytes) {
        Ok(s) => s.to_string(),
        Err(_) => bytes.iter().map(|&b| b as char).collect(),
    }
}

fn decode_utf16_le(bytes: &[u8]) -> String {
    let units: Vec<u16> = bytes
        .chunks_exact(2)
        .map(|c| u16::from_le_bytes([c[0], c[1]]))
        .collect();
    String::from_utf16_lossy(&units)
}

fn decode_utf16_be(bytes: &[u8]) -> String {
    let units: Vec<u16> = bytes
        .chunks_exact(2)
        .map(|c| u16::from_be_bytes([c[0], c[1]]))
        .collect();
    String::from_utf16_lossy(&units)
}

fn set_status(s: Status) {
    *STATUS.lock() = s;
}

fn set_error_msg(msg: Option<String>) {
    *ERROR_MSG.lock() = msg;
}

// ── Test helpers (shared lock serializes all global-state tests) ─────

#[cfg(test)]
pub(crate) static CONTENT_INDEX_TEST_LOCK: Mutex<()> = Mutex::new(());

#[cfg(test)]
pub(crate) fn reset_for_test() {
    *STATUS.lock() = Status::Empty;
    DIRTY.lock().clear();
    *ERROR_MSG.lock() = None;
    *BUILD_STATE.lock() = BuildState::default();
}

#[cfg(test)]
pub(crate) fn set_status_for_test(s: Status) {
    set_status(s);
}

#[cfg(test)]
pub(crate) fn build_for_test(
    db_path: &str,
    root: &str,
    mode: Mode,
    cancel: &AtomicBool,
    pause: &AtomicBool,
) -> BuildOutcome {
    let prior = begin_build().expect("begin_build should succeed in tests");
    run_build(db_path, root, mode, prior, cancel, pause)
}

#[cfg(test)]
pub(crate) fn is_paused_for_test() -> bool {
    BUILD_STATE.lock().paused
}

#[cfg(test)]
pub(crate) fn processed_for_test() -> u64 {
    BUILD_STATE.lock().processed
}

#[cfg(test)]
pub(crate) fn scratch_dir(prefix: &str) -> tempfile::TempDir {
    // tempfile's default macOS location (/var/folders/...) is system-
    // protected by our own filter; create under target/ instead.
    let base = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("target")
        .join("content-index-tests");
    std::fs::create_dir_all(&base).unwrap();
    tempfile::Builder::new()
        .prefix(prefix)
        .tempdir_in(&base)
        .unwrap()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;
    use std::sync::atomic::{AtomicBool as TestBool, Ordering as TestOrdering};

    fn lock() -> parking_lot::MutexGuard<'static, ()> {
        CONTENT_INDEX_TEST_LOCK.lock()
    }

    fn tmp_db() -> (tempfile::TempDir, String) {
        let dir = scratch_dir("db");
        let db = dir.path().join("content_index.sqlite");
        let db_path = db.to_string_lossy().to_string();
        (dir, db_path)
    }

    fn write_file(dir: &Path, name: &str, contents: &[u8]) -> String {
        let p = dir.join(name);
        std::fs::write(&p, contents).unwrap();
        p.to_string_lossy().to_string()
    }

    fn run_query(db: &str, q: &str) -> Vec<String> {
        let mut out = Vec::new();
        query(db, q, 500, &mut |r| out.push(r.path)).unwrap();
        out
    }

    // ── Schema / FTS5 ──────────────────────────────────────────────

    #[test]
    fn test_schema_created_and_user_version_stamped() {
        let _g = lock();
        reset_for_test();
        let (_d, db) = tmp_db();
        init(&db).unwrap();
        assert_eq!(status(), Status::Empty);

        let conn = Connection::open(&db).unwrap();
        let version: i32 = conn.query_row("PRAGMA user_version", [], |r| r.get(0)).unwrap();
        assert_eq!(version, SCHEMA_VERSION);

        // Tables exist.
        for table in ["documents", "content_fts", "meta"] {
            let n: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM sqlite_master WHERE type IN ('table','virtual table') AND name = ?1",
                    params![table],
                    |r| r.get(0),
                )
                .unwrap();
            assert_eq!(n, 1, "table {} must exist", table);
        }
    }

    #[test]
    fn test_fts5_available_in_bundled_sqlite() {
        let _g = lock();
        let (_d, db) = tmp_db();
        let conn = open_configured(&db).unwrap();
        assert!(has_fts5(&conn).unwrap(), "bundled SQLite must expose FTS5");
    }

    #[test]
    fn test_init_idempotent_preserves_data() {
        let _g = lock();
        reset_for_test();
        let (_d, db) = tmp_db();
        init(&db).unwrap();
        // Second init must not drop data or change version.
        let conn = Connection::open(&db).unwrap();
        conn.execute(
            "INSERT INTO documents(path, mtime, size, body, indexed_at) VALUES('x', 1, 1, 'hello', 1)",
            [],
        )
        .unwrap();
        drop(conn);

        init(&db).unwrap();
        let conn = Connection::open(&db).unwrap();
        let n: i64 = conn.query_row("SELECT COUNT(*) FROM documents", [], |r| r.get(0)).unwrap();
        assert_eq!(n, 1, "idempotent re-init must not drop documents");
    }

    // ── Encoding ────────────────────────────────────────────────────

    #[test]
    fn test_decode_utf8_bom() {
        let mut v = vec![0xEF, 0xBB, 0xBF];
        v.extend_from_slice("héllo".as_bytes());
        assert_eq!(decode_text(&v), "héllo");
    }

    #[test]
    fn bom_text_reaches_index_and_binary_stays_excluded() {
        let _g = lock();
        reset_for_test();
        let (_d, db) = tmp_db();
        let dir = scratch_dir("bom");
        let units = "project 中文".encode_utf16();
        let mut le = vec![0xff, 0xfe];
        let mut be = vec![0xfe, 0xff];
        for unit in units {
            le.extend(unit.to_le_bytes());
            be.extend(unit.to_be_bytes());
        }
        write_file(dir.path(), "le.txt", &le);
        write_file(dir.path(), "be.txt", &be);
        init(&db).unwrap();
        let flag = TestBool::new(false);
        build_for_test(&db, dir.path().to_str().unwrap(), Mode::Incremental, &flag, &flag);
        assert_eq!(run_query(&db, "project").len(), 2);
    }

    #[test]
    fn binary_or_partial_utf16_is_not_indexed() {
        let dir = scratch_dir("invalid-bom");
        for (name, bytes) in [
            ("binary.txt", &[65, 0, 66, 0][..]),
            ("odd.txt", &[255, 254, 65][..]),
            ("nul.txt", &[255, 254, 0, 0, 0, 0][..]),
        ] {
            let path = write_file(dir.path(), name, bytes);
            assert!(read_body(&path, bytes.len() as u64).is_none());
        }
    }

    #[test]
    fn test_decode_utf16_le_bom() {
        let mut v = vec![0xFF, 0xFE];
        for u in "hi".encode_utf16() {
            v.extend_from_slice(&u.to_le_bytes());
        }
        assert_eq!(decode_text(&v), "hi");
    }

    #[test]
    fn test_decode_utf16_be_bom() {
        let mut v = vec![0xFE, 0xFF];
        for u in "hi".encode_utf16() {
            v.extend_from_slice(&u.to_be_bytes());
        }
        assert_eq!(decode_text(&v), "hi");
    }

    #[test]
    fn test_decode_latin1_fallback() {
        let bytes = vec![0xE9, 0x20, 0xFF]; // 0xE9 alone is invalid UTF-8
        assert_eq!(decode_text(&bytes), "é ÿ");
    }

    #[test]
    fn test_decode_utf8_strict() {
        assert_eq!(decode_text("plain ascii".as_bytes()), "plain ascii");
    }

    // ── Allowlist / bounds ──────────────────────────────────────────

    #[test]
    fn test_is_indexable_allowlist() {
        assert!(is_indexable_path("/a/b/file.md"));
        assert!(is_indexable_path("/a/b/file.TXT"));
        assert!(is_indexable_path("/a/b/README"));
        assert!(is_indexable_path("/a/b/Dockerfile"));
        assert!(!is_indexable_path("/a/b/file.pdf"));
        assert!(!is_indexable_path("/a/b/file.docx"));
        assert!(!is_indexable_path("/a/b/noextension"));
    }

    #[test]
    fn test_oversize_and_binary_skipped() {
        let _g = lock();
        reset_for_test();
        let (_d, db) = tmp_db();
        let dir = scratch_dir("t");
        init(&db).unwrap();

        // > 4 MiB file.
        let big = dir.path().join("big.txt");
        std::fs::write(&big, vec![b'a'; (MAX_FILE_SIZE + 1) as usize]).unwrap();
        // Binary (NUL in first 8 KiB).
        let bin = dir.path().join("bin.txt");
        let mut binbytes = vec![b'x'; SNIFF_LEN + 10];
        binbytes[100] = 0;
        std::fs::write(&bin, binbytes).unwrap();
        // Normal text file.
        write_file(dir.path(), "ok.txt", b"hello world");

        let cancel = TestBool::new(false);
        let pause = TestBool::new(false);
        assert_eq!(
            build_for_test(&db, dir.path().to_str().unwrap(), Mode::Incremental, &cancel, &pause),
            BuildOutcome::Completed
        );
        assert_eq!(status(), Status::Ready);

        let conn = Connection::open(&db).unwrap();
        let n: i64 = conn.query_row("SELECT COUNT(*) FROM documents", [], |r| r.get(0)).unwrap();
        assert_eq!(n, 1, "only the normal text file should be indexed");
    }

    // ── Build / query ───────────────────────────────────────────────

    #[test]
    fn test_full_build_and_query() {
        let _g = lock();
        reset_for_test();
        let (_d, db) = tmp_db();
        let dir = scratch_dir("t");
        write_file(dir.path(), "a.txt", b"the quick brown fox");
        write_file(dir.path(), "b.md", b"lazy dog");

        init(&db).unwrap();
        let cancel = TestBool::new(false);
        let pause = TestBool::new(false);
        assert_eq!(
            build_for_test(&db, dir.path().to_str().unwrap(), Mode::Incremental, &cancel, &pause),
            BuildOutcome::Completed
        );
        assert_eq!(status(), Status::Ready);

        let hits = run_query(&db, "fox");
        assert_eq!(hits.len(), 1);
        assert!(hits[0].ends_with("a.txt"));

        let none = run_query(&db, "zzzznope");
        assert!(none.is_empty());
    }

    #[test]
    fn test_identity_unchanged_not_reindexed() {
        let _g = lock();
        reset_for_test();
        let (_d, db) = tmp_db();
        let dir = scratch_dir("t");
        write_file(dir.path(), "a.txt", b"content one");

        init(&db).unwrap();
        let cancel = TestBool::new(false);
        let pause = TestBool::new(false);
        build_for_test(&db, dir.path().to_str().unwrap(), Mode::Incremental, &cancel, &pause);
        // Rebuild (mode=1) into a fresh temp DB and confirm identical count.
        assert_eq!(
            build_for_test(&db, dir.path().to_str().unwrap(), Mode::Rebuild, &cancel, &pause),
            BuildOutcome::Completed
        );
        let conn = Connection::open(&db).unwrap();
        let n: i64 = conn.query_row("SELECT COUNT(*) FROM documents", [], |r| r.get(0)).unwrap();
        assert_eq!(n, 1);
    }

    #[test]
    fn dirty_same_size_same_mtime_refreshes_body_and_chunks() {
        let _g = lock();
        reset_for_test();
        let (_d, db) = tmp_db();
        let dir = scratch_dir("dirty");
        let path = write_file(dir.path(), "same.txt", b"alpha");
        let original = std::fs::metadata(&path).unwrap().modified().unwrap();
        init(&db).unwrap();
        let flag = TestBool::new(false);
        let build = || build_for_test(&db, dir.path().to_str().unwrap(), Mode::Incremental, &flag, &flag);
        assert_eq!(build(), BuildOutcome::Completed);
        assert_eq!(run_query(&db, "alpha").len(), 1);
        std::fs::write(&path, b"bravo").unwrap();
        std::fs::File::options().write(true).open(&path).unwrap()
            .set_modified(original).unwrap();
        mark_dirty(&path);
        assert_eq!(build(), BuildOutcome::Completed);
        assert_eq!(run_query(&db, "bravo").len(), 1);
        assert!(run_query(&db, "alpha").is_empty());
        let conn = Connection::open(&db).unwrap();
        let body: String = conn.query_row("SELECT body FROM documents", [], |row| row.get(0)).unwrap();
        assert_eq!(body, "bravo");
        let (count, text): (i64, String) = conn.query_row(
            "SELECT COUNT(*), MIN(text) FROM chunks", [], |row| Ok((row.get(0)?, row.get(1)?)),
        ).unwrap();
        assert_eq!(count, 1, "old document chunks must not be orphaned");
        assert_eq!(text, "bravo");
    }

    #[test]
    fn test_dirty_update_and_delete() {
        let _g = lock();
        reset_for_test();
        let (_d, db) = tmp_db();
        let dir = scratch_dir("t");
        let a = write_file(dir.path(), "a.txt", b"old content");

        init(&db).unwrap();
        let cancel = TestBool::new(false);
        let pause = TestBool::new(false);
        build_for_test(&db, dir.path().to_str().unwrap(), Mode::Incremental, &cancel, &pause);
        assert_eq!(status(), Status::Ready);

        // Update: modify mtime + content, mark dirty, incremental re-index.
        std::fs::write(&a, b"new content here").unwrap();
        mark_dirty(&a);
        build_for_test(&db, dir.path().to_str().unwrap(), Mode::Incremental, &cancel, &pause);
        assert_eq!(status(), Status::Ready);
        let hits = run_query(&db, "new");
        assert_eq!(hits.len(), 1);

        // Delete: remove the file, mark dirty, incremental removes the doc.
        std::fs::remove_file(&a).unwrap();
        mark_dirty(&a);
        build_for_test(&db, dir.path().to_str().unwrap(), Mode::Incremental, &cancel, &pause);
        assert_eq!(status(), Status::Ready);
        let conn = Connection::open(&db).unwrap();
        let n: i64 = conn.query_row("SELECT COUNT(*) FROM documents", [], |r| r.get(0)).unwrap();
        assert_eq!(n, 0, "deleted file must be removed from the index");
    }

    // ── Cancel / checkpoint / resume ────────────────────────────────

    #[test]
    fn test_cancel_commits_checkpoint_then_resume() {
        let _g = lock();
        reset_for_test();
        let (_d, db) = tmp_db();
        let dir = scratch_dir("t");
        let total = 4000usize;
        for i in 0..total {
            write_file(dir.path(), &format!("file_{:05}.txt", i), b"some text");
        }

        init(&db).unwrap();

        let cancel = Arc::new(TestBool::new(false));
        let pause = Arc::new(TestBool::new(false));
        let (c2, p2, root, dbr) = (
            Arc::clone(&cancel),
            Arc::clone(&pause),
            dir.path().to_str().unwrap().to_string(),
            db.clone(),
        );
        let handle = std::thread::spawn(move || {
            build_for_test(&dbr, &root, Mode::Incremental, &c2, &p2)
        });

        // Wait until at least one batch (500 docs) is committed, then cancel
        // mid-walk so a checkpoint exists for the resume path.
        let deadline = std::time::Instant::now() + Duration::from_secs(120);
        while processed_for_test() < 600 && std::time::Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(2));
        }
        assert!(
            processed_for_test() >= 600,
            "build should have committed at least one batch"
        );
        cancel.store(true, TestOrdering::Relaxed);
        let outcome = handle.join().unwrap();
        assert_eq!(outcome, BuildOutcome::Cancelled);
        assert_eq!(status(), Status::Cancelled);

        // A checkpoint must have been committed (some documents persisted).
        let conn = Connection::open(&db).unwrap();
        let n: i64 = conn.query_row("SELECT COUNT(*) FROM documents", [], |r| r.get(0)).unwrap();
        assert!(n > 0, "cancelled build must retain committed documents");
        drop(conn);

        // Resume completes the build (clear the cancel flag first).
        cancel.store(false, TestOrdering::Relaxed);
        assert_eq!(
            build_for_test(&db, dir.path().to_str().unwrap(), Mode::Incremental, &cancel, &pause),
            BuildOutcome::Completed
        );
        assert_eq!(status(), Status::Ready);
        let conn = Connection::open(&db).unwrap();
        let n: i64 = conn.query_row("SELECT COUNT(*) FROM documents", [], |r| r.get(0)).unwrap();
        assert_eq!(n as usize, total, "resume must reach the full document count");
    }

    #[test]
    fn test_resume_skips_committed_checkpoint() {
        let _g = lock();
        reset_for_test();
        let (_d, db) = tmp_db();
        let dir = scratch_dir("t");
        write_file(dir.path(), "a.txt", b"alpha");
        let b = write_file(dir.path(), "b.txt", b"beta");

        init(&db).unwrap();
        let cancel = TestBool::new(false);
        let pause = TestBool::new(false);

        // Build a.txt + b.txt for real.
        build_for_test(&db, dir.path().to_str().unwrap(), Mode::Incremental, &cancel, &pause);
        assert_eq!(status(), Status::Ready);

        // Simulate a cancelled build with checkpoint = b.txt.
        {
            let conn = Connection::open(&db).unwrap();
            conn.execute(
                "INSERT INTO meta(key, value) VALUES('checkpoint_path', ?1)
                 ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                params![b.as_str()],
            )
            .unwrap();
        }
        set_status_for_test(Status::Cancelled);

        // A new file appears after the checkpoint.
        write_file(dir.path(), "c.txt", b"gamma");

        // Resume: only c.txt (> checkpoint) should be newly indexed.
        assert_eq!(
            build_for_test(&db, dir.path().to_str().unwrap(), Mode::Incremental, &cancel, &pause),
            BuildOutcome::Completed
        );
        assert_eq!(status(), Status::Ready);
        assert_eq!(run_query(&db, "gamma").len(), 1, "c.txt must be indexed on resume");
        let conn = Connection::open(&db).unwrap();
        let n: i64 = conn.query_row("SELECT COUNT(*) FROM documents", [], |r| r.get(0)).unwrap();
        assert_eq!(n, 3, "all three documents must be present after resume");
    }

    // ── Corruption / migration ──────────────────────────────────────

    #[test]
    fn test_corruption_backup_and_rebuild() {
        let _g = lock();
        reset_for_test();
        let (dir, db) = tmp_db();
        // Write garbage so SQLite open fails with NOTADB.
        std::fs::write(&db, b"this is not a sqlite database at all, definitely corrupt").unwrap();

        init(&db).unwrap();

        assert_eq!(status(), Status::Empty, "corruption → backup + empty rebuild");
        // A backup file must exist.
        let parent = dir.path();
        let has_backup = std::fs::read_dir(parent).unwrap().flatten().any(|e| {
            e.file_name()
                .to_string_lossy()
                .contains(".corrupt-")
        });
        assert!(has_backup, "corrupt DB must be renamed to a .corrupt-* backup");
        // The main DB is now a valid fresh SQLite file.
        let conn = Connection::open(&db).unwrap();
        let v: i32 = conn.query_row("PRAGMA user_version", [], |r| r.get(0)).unwrap();
        assert_eq!(v, SCHEMA_VERSION);
    }

    #[test]
    fn test_future_version_untouched() {
        let _g = lock();
        reset_for_test();
        let (_d, db) = tmp_db();
        // Build a v1 DB with one document, then bump user_version to 2.
        init(&db).unwrap();
        {
            let conn = Connection::open(&db).unwrap();
            conn.execute_batch(
                "INSERT INTO documents(path, mtime, size, body, indexed_at) VALUES('/future.txt', 1, 1, 'future', 1);",
            )
            .unwrap();
            conn.execute_batch("PRAGMA user_version = 99;").unwrap();
        }

        reset_for_test();
        init(&db).unwrap();

        // Future version: skip schema ops, keep data, report ready.
        assert_eq!(status(), Status::Ready, "future-version DB keeps its data");
        let conn = Connection::open(&db).unwrap();
        let v: i32 = conn.query_row("PRAGMA user_version", [], |r| r.get(0)).unwrap();
        assert_eq!(v, 99, "user_version must remain untouched for future versions");
        let n: i64 = conn.query_row("SELECT COUNT(*) FROM documents", [], |r| r.get(0)).unwrap();
        assert_eq!(n, 1, "future-version data must not be modified");
    }

    // ── Pause / resume ──────────────────────────────────────────────

    #[test]
    fn test_pause_blocks_then_resume() {
        let _g = lock();
        reset_for_test();
        let (_d, db) = tmp_db();
        let dir = scratch_dir("t");
        for i in 0..2000usize {
            write_file(dir.path(), &format!("file_{:05}.txt", i), b"pause test content");
        }
        init(&db).unwrap();

        let cancel = Arc::new(TestBool::new(false));
        let pause = Arc::new(TestBool::new(true)); // pre-paused
        let (c2, p2, root, dbr) = (
            Arc::clone(&cancel),
            Arc::clone(&pause),
            dir.path().to_str().unwrap().to_string(),
            db.clone(),
        );
        let handle = std::thread::spawn(move || {
            build_for_test(&dbr, &root, Mode::Incremental, &c2, &p2)
        });

        // Wait until the loop enters the paused wait.
        let deadline = std::time::Instant::now() + Duration::from_secs(60);
        while !is_paused_for_test() && std::time::Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(2));
        }
        assert!(is_paused_for_test(), "build must observe the pause flag");
        assert_eq!(status(), Status::Indexing, "paused build stays indexing");

        // Resume and let it finish.
        pause.store(false, TestOrdering::Relaxed);
        assert_eq!(handle.join().unwrap(), BuildOutcome::Completed);
        assert_eq!(status(), Status::Ready);
    }

    #[test]
    fn test_root_unreadable_sets_error() {
        let _g = lock();
        reset_for_test();
        let (_d, db) = tmp_db();
        init(&db).unwrap();
        let cancel = TestBool::new(false);
        let pause = TestBool::new(false);
        let outcome = build_for_test(&db, "/nonexistent/root/xyz", Mode::Incremental, &cancel, &pause);
        assert_eq!(outcome, BuildOutcome::Failed);
        assert_eq!(status(), Status::Error);
        // Error message surfaced in stats.
        let json: serde_json::Value = serde_json::from_str(&stats_json()).unwrap();
        assert!(json.get("error").is_some());
    }

    #[test]
    fn test_stats_reflects_document_count() {
        let _g = lock();
        reset_for_test();
        let (_d, db) = tmp_db();
        let dir = scratch_dir("t");
        write_file(dir.path(), "a.txt", b"one");
        write_file(dir.path(), "b.txt", b"two");
        init(&db).unwrap();
        let cancel = TestBool::new(false);
        let pause = TestBool::new(false);
        build_for_test(&db, dir.path().to_str().unwrap(), Mode::Incremental, &cancel, &pause);
        let json: serde_json::Value = serde_json::from_str(&stats_json()).unwrap();
        assert_eq!(json["status"], 2);
        assert_eq!(json["document_count"], 2);
        assert_eq!(json["paused"], false);
    }

    // ── Hybrid retrieval (schema v2) ───────────────────────────────

    #[test]
    fn test_embedding_is_deterministic_and_normalized() {
        let a = embed_text("FlowFinder 项目发票 2026");
        let b = embed_text("FlowFinder 项目发票 2026");
        assert_eq!(a.len(), EMBED_DIM);
        assert_eq!(a, b, "embedding must be deterministic across calls");
        let norm = a.iter().map(|x| x * x).sum::<f32>().sqrt();
        assert!((norm - 1.0).abs() < 1e-4, "embedding must be L2-normalized, got {}", norm);
    }

    #[test]
    fn test_embedding_similarity_tracks_shared_tokens() {
        let base = embed_text("年度发票 报销 凭证");
        let near = embed_text("发票 报销 单据");
        let far = embed_text("kubernetes deployment yaml");
        assert!(
            cosine(&base, &near) > cosine(&base, &far),
            "shared Chinese tokens must score higher than unrelated text"
        );
    }

    #[test]
    fn test_chunking_respects_size_and_overlap() {
        let body: String = "字".repeat(CHUNK_CHARS * 2);
        let chunks = chunk_body(&body);
        assert!(chunks.len() >= 3, "long body must split, got {}", chunks.len());
        assert!(chunks.iter().all(|c| c.chars().count() <= CHUNK_CHARS));
        // Overlap: the tail of chunk 0 reappears at the head of chunk 1.
        let tail: String = chunks[0].chars().skip(CHUNK_CHARS - CHUNK_OVERLAP).collect();
        assert!(chunks[1].starts_with(&tail), "adjacent chunks must overlap");
    }

    #[test]
    fn test_chunking_caps_chunk_count() {
        let body: String = "x".repeat(CHUNK_CHARS * (MAX_CHUNKS_PER_DOC + 10));
        assert_eq!(chunk_body(&body).len(), MAX_CHUNKS_PER_DOC);
        assert!(chunk_body("").is_empty());
    }

    #[test]
    fn test_build_persists_chunks_for_each_document() {
        let _g = lock();
        reset_for_test();
        let (_d, db) = tmp_db();
        let dir = scratch_dir("t");
        write_file(dir.path(), "note.md", "发票 报销 会议室".as_bytes());
        init(&db).unwrap();
        let cancel = TestBool::new(false);
        let pause = TestBool::new(false);
        assert_eq!(
            build_for_test(&db, dir.path().to_str().unwrap(), Mode::Incremental, &cancel, &pause),
            BuildOutcome::Completed
        );
        let conn = Connection::open(&db).unwrap();
        let n: i64 = conn.query_row("SELECT COUNT(*) FROM chunks", [], |r| r.get(0)).unwrap();
        assert!(n >= 1, "every indexed document must persist at least one chunk");
        let dim: i64 = conn
            .query_row("SELECT length(embedding) FROM chunks LIMIT 1", [], |r| r.get(0))
            .unwrap();
        assert_eq!(dim as usize, EMBED_DIM * 4, "blob must hold EMBED_DIM f32 values");
    }

    #[test]
    fn test_hybrid_query_fuses_lexical_and_vector_arms() {
        let _g = lock();
        reset_for_test();
        let (_d, db) = tmp_db();
        let dir = scratch_dir("t");
        // Lexical hit: the query string appears verbatim.
        write_file(dir.path(), "invoice-2026.txt", "quarterly invoice summary".as_bytes());
        // Vector-only hit: shares Chinese tokens but not the literal query.
        write_file(dir.path(), "note-zh.txt", "这是一份年度发票的报销凭证记录".as_bytes());
        write_file(dir.path(), "unrelated.txt", "kubernetes deployment manifests".as_bytes());
        init(&db).unwrap();
        let cancel = TestBool::new(false);
        let pause = TestBool::new(false);
        build_for_test(&db, dir.path().to_str().unwrap(), Mode::Incremental, &cancel, &pause);

        let mut hits: Vec<HybridHit> = Vec::new();
        hybrid_query(&db, "发票", 10, &mut |h| hits.push(h)).unwrap();
        assert!(!hits.is_empty(), "hybrid query must return the Chinese note");
        assert!(
            hits[0].path.ends_with("note-zh.txt"),
            "vector arm must rank the token-sharing note first, got {:?}",
            hits.iter().map(|h| h.path.clone()).collect::<Vec<_>>()
        );
        assert!(!hits.iter().any(|h| h.path.ends_with("unrelated.txt")), "unrelated doc must not match");

        // A literal English query must be served by the lexical arm.
        let mut hits2: Vec<HybridHit> = Vec::new();
        hybrid_query(&db, "invoice", 10, &mut |h| hits2.push(h)).unwrap();
        assert!(
            hits2.iter().any(|h| h.path.ends_with("invoice-2026.txt") && h.lexical_rank.is_some()),
            "lexical arm must report a rank for the literal match"
        );
        assert!(hits2.iter().any(|h| !h.snippet.is_empty()), "hits must carry a snippet");
    }

    #[test]
    fn test_hybrid_query_limit_and_empty_query() {
        let _g = lock();
        reset_for_test();
        let (_d, db) = tmp_db();
        let dir = scratch_dir("t");
        for i in 0..6 {
            write_file(dir.path(), &format!("doc{}.txt", i), format!("shared token {}", i).as_bytes());
        }
        init(&db).unwrap();
        let cancel = TestBool::new(false);
        let pause = TestBool::new(false);
        build_for_test(&db, dir.path().to_str().unwrap(), Mode::Incremental, &cancel, &pause);

        let mut hits: Vec<HybridHit> = Vec::new();
        hybrid_query(&db, "shared", 2, &mut |h| hits.push(h)).unwrap();
        assert_eq!(hits.len(), 2, "max_results must cap the fused result set");

        let mut empty: Vec<HybridHit> = Vec::new();
        hybrid_query(&db, "   ", 10, &mut |h| empty.push(h)).unwrap();
        assert!(empty.is_empty(), "blank query must not match anything");
    }

    #[test]
    fn test_deleting_document_removes_its_chunks() {
        let _g = lock();
        reset_for_test();
        let (_d, db) = tmp_db();
        let dir = scratch_dir("t");
        let file = write_file(dir.path(), "gone.txt", "临时 报销 凭证内容".as_bytes());
        init(&db).unwrap();
        let cancel = TestBool::new(false);
        let pause = TestBool::new(false);
        build_for_test(&db, dir.path().to_str().unwrap(), Mode::Incremental, &cancel, &pause);
        let before: i64 = {
            let conn = Connection::open(&db).unwrap();
            conn.query_row("SELECT COUNT(*) FROM chunks", [], |r| r.get(0)).unwrap()
        };
        assert!(before >= 1);

        std::fs::remove_file(&file).unwrap();
        mark_dirty(&file);
        assert_eq!(
            build_for_test(&db, dir.path().to_str().unwrap(), Mode::Incremental, &cancel, &pause),
            BuildOutcome::Completed
        );
        let after: i64 = {
            let conn = Connection::open(&db).unwrap();
            conn.query_row("SELECT COUNT(*) FROM chunks", [], |r| r.get(0)).unwrap()
        };
        assert_eq!(after, 0, "deleted documents must not leave orphan chunks");
    }
}

// ── FFI-level integration tests ──────────────────────────────────────
//
// Exercised through the public FFI surface so the callback ownership and
// OnceLock path contracts are covered. Runs under the same shared lock as
// the core tests, and is the only test that sets CONTENT_INDEX_DB_PATH.

#[cfg(test)]
mod ffi_tests {
    use super::*;
    use std::ffi::{CStr, CString};

    extern "C" fn collect_path(result: *const crate::ffi::FFSearchResult, user_data: *mut std::os::raw::c_void) {
        if result.is_null() || user_data.is_null() {
            return;
        }
        let hits = unsafe { &mut *(user_data as *mut Vec<String>) };
        unsafe {
            let path = CStr::from_ptr((*result).path).to_string_lossy().to_string();
            hits.push(path);
        }
    }

    #[test]
    fn test_ffi_init_build_query_stats_cancel_flow() {
        let _g = CONTENT_INDEX_TEST_LOCK.lock();
        reset_for_test();

        let dir = scratch_dir("t");
        let db = dir.path().join("content_index.sqlite");
        let db_path = db.to_string_lossy().to_string();
        let root = scratch_dir("t");
        let a = root.path().join("alpha.txt");
        std::fs::write(&a, b"ffi needle content").unwrap();

        let db_c = CString::new(db_path.as_str()).unwrap();

        // init
        assert_eq!(crate::ffi::ff_content_index_init(db_c.as_ptr()), crate::ffi::FF_OK);
        assert_eq!(crate::ffi::ff_content_index_status(), crate::ffi::FF_CONTENT_INDEX_STATUS_EMPTY);

        // query before ready → NOT_FOUND
        let q = CString::new("needle").unwrap();
        let mut hits: Vec<String> = Vec::new();
        let rc = crate::ffi::ff_content_index_query(
            q.as_ptr(),
            500,
            collect_path,
            &mut hits as *mut Vec<String> as *mut std::os::raw::c_void,
        );
        assert_eq!(rc, crate::ffi::FF_ERR_NOT_FOUND);

        // start (mode=0)
        let root_c = CString::new(root.path().to_str().unwrap()).unwrap();
        let mut handle: u64 = 0;
        assert_eq!(
            crate::ffi::ff_content_index_start(root_c.as_ptr(), 0, &mut handle),
            crate::ffi::FF_OK
        );
        assert!(handle != 0);

        // poll until ready
        let deadline = std::time::Instant::now() + Duration::from_secs(60);
        while crate::ffi::ff_content_index_status() == crate::ffi::FF_CONTENT_INDEX_STATUS_INDEXING
            && std::time::Instant::now() < deadline
        {
            std::thread::sleep(Duration::from_millis(5));
        }
        assert_eq!(crate::ffi::ff_content_index_status(), crate::ffi::FF_CONTENT_INDEX_STATUS_READY);

        // query after ready → OK with one hit
        let mut hits: Vec<String> = Vec::new();
        let rc = crate::ffi::ff_content_index_query(
            q.as_ptr(),
            500,
            collect_path,
            &mut hits as *mut Vec<String> as *mut std::os::raw::c_void,
        );
        assert_eq!(rc, crate::ffi::FF_OK);
        assert_eq!(hits.len(), 1);
        assert!(hits[0].ends_with("alpha.txt"));

        // stats
        let stats_ptr = crate::ffi::ff_content_index_stats();
        assert!(!stats_ptr.is_null());
        let json: serde_json::Value = {
            let s = unsafe { CStr::from_ptr(stats_ptr).to_string_lossy().to_string() };
            serde_json::from_str(&s).unwrap()
        };
        assert_eq!(json["status"], 2);
        assert_eq!(json["document_count"], 1);
        crate::ffi::ff_free_string(stats_ptr);

        // mark_dirty on a deleted file, then incremental removes it
        std::fs::remove_file(&a).unwrap();
        let a_c = CString::new(a.to_string_lossy().to_string()).unwrap();
        assert_eq!(crate::ffi::ff_content_index_mark_dirty(a_c.as_ptr()), crate::ffi::FF_OK);
        let mut handle2: u64 = 0;
        assert_eq!(
            crate::ffi::ff_content_index_start(root_c.as_ptr(), 0, &mut handle2),
            crate::ffi::FF_OK
        );
        let deadline = std::time::Instant::now() + Duration::from_secs(60);
        while crate::ffi::ff_content_index_status() == crate::ffi::FF_CONTENT_INDEX_STATUS_INDEXING
            && std::time::Instant::now() < deadline
        {
            std::thread::sleep(Duration::from_millis(5));
        }
        assert_eq!(crate::ffi::ff_content_index_status(), crate::ffi::FF_CONTENT_INDEX_STATUS_READY);
        let mut hits: Vec<String> = Vec::new();
        let rc = crate::ffi::ff_content_index_query(
            q.as_ptr(),
            500,
            collect_path,
            &mut hits as *mut Vec<String> as *mut std::os::raw::c_void,
        );
        assert_eq!(rc, crate::ffi::FF_OK);
        assert!(hits.is_empty(), "deleted file must no longer match");

        // cancel an invalid handle → NOT_FOUND
        assert_eq!(
            crate::ffi::ff_content_index_cancel(u64::MAX),
            crate::ffi::FF_ERR_NOT_FOUND
        );
    }
}
