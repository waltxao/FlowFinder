#ifndef FF_FFI_H
#define FF_FFI_H

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ── Error codes ────────────────────────────────────────────── */
typedef enum {
    FF_OK = 0,
    FF_ERR_GENERIC = -1,
    FF_ERR_INVALID_PATH = -2,
    FF_ERR_IO = -3,
    FF_ERR_NOT_FOUND = -4,
    FF_ERR_DUPLICATE = -5,
    FF_ERR_PERMISSION_DENIED = -6,
} ff_error_t;

/* ── Directory entry (C-compatible) ─────────────────────────── */
typedef struct {
    char *name;
    char *path;
    char *extension;
    bool is_dir;
    bool is_file;
    bool is_symlink;
    bool is_hidden;
    bool is_system_protected;
    uint64_t size;
    int64_t modified;
    int64_t created;
} FFEntryRef;

/* ── Duplicate file info ─────────────────────────────────── */
typedef struct {
    char *id;
    char *path;
    char *name;
    uint64_t size;
    int64_t modified;
} FFDuplicateFile;

/* ── Duplicate group info ──────────────────────────────────── */
typedef struct {
    char *id;
    char *hash;
    uint64_t size;
    FFDuplicateFile *files;
    size_t file_count;
} FFDuplicateGroup;

/* ── Search result ───────────────────────────────────────── */
typedef struct {
    char *path;
    char *name;
    uint64_t size;
    int64_t modified;
    bool is_dir;
} FFSearchResult;

/* ── Search filters ──────────────────────────────────────── */
typedef struct {
    const char *file_types;
    uint64_t min_size;
    uint64_t max_size;
    int64_t modified_after;
    int64_t modified_before;
    bool has_file_types;
    bool has_min_size;
    bool has_max_size;
    bool has_modified_after;
    bool has_modified_before;
} FFSearchFilters;

/* ── Callback types ───────────────────────────────────────── */
typedef void (*FFEntryCallback)(const FFEntryRef *entry, void *user_data);
typedef void (*FFDedupProgressCallback)(size_t scanned, size_t total, void *user_data);
typedef void (*FFDedupGroupCallback)(const FFDuplicateGroup *group, void *user_data);
typedef void (*FFSearchCallback)(const FFSearchResult *result, void *user_data);
typedef void (*FFBatchProgressCallback)(size_t completed, size_t total,
                                        const char *current_file, void *user_data);

/* ── Directory listing API ──────────────────────────────────── */
ff_error_t ff_list_dir(const char *path, FFEntryCallback callback, void *user_data);

/* ── File operations API ───────────────────────────────────── */
ff_error_t ff_copy_file(const char *src, const char *dst);
ff_error_t ff_move_file(const char *src, const char *dst);
ff_error_t ff_delete_file(const char *path);
ff_error_t ff_delete_dir(const char *path);
ff_error_t ff_create_dir(const char *path);
ff_error_t ff_rename(const char *src, const char *dst);

/* ── Parallel Batch Operations (rayon-backed) ─────────────── */
/* Returns number of successful operations (>= 0); FF_ERR_INVALID_PATH on null inputs. */
int ff_parallel_copy(const char *const *srcs, size_t src_count, const char *dst_dir,
                     FFBatchProgressCallback progress, void *user_data);
int ff_parallel_move(const char *const *srcs, size_t src_count, const char *dst_dir,
                     FFBatchProgressCallback progress, void *user_data);
/* Optional outcomes[src_count]: 1 = success, 0 = failure, in input order on nonnegative return. */
int ff_parallel_transfer(const char *const *srcs, size_t src_count, const char *dst_dir,
                         int moving, uint8_t *outcomes, FFBatchProgressCallback progress, void *user_data);
int ff_parallel_delete(const char *const *paths, size_t path_count,
                       FFBatchProgressCallback progress, void *user_data);

/* ── Duplicate file detection API ─────────────────────────── */
ff_error_t ff_scan_duplicates(const char *path,
                              FFDedupProgressCallback progress_callback,
                              FFDedupGroupCallback group_callback,
                              void *user_data);
/* Like ff_scan_duplicates, but writes a per-scan cancel handle to
 * *out_handle before the scan starts. Pass NULL to ignore the handle.
 * Cancel the scan with ff_cancel_scan_by_id(handle). */
ff_error_t ff_scan_duplicates_ex(const char *path,
                                 FFDedupProgressCallback progress_callback,
                                 FFDedupGroupCallback group_callback,
                                 void *user_data,
                                 uint64_t *out_handle);
/* Cancel the current (first-started) active scan. Each scan owns an
 * independent cancel flag, so other in-flight scans are unaffected. */
void ff_cancel_scan(void);
/* Cancel a specific scan by its handle. Returns FF_OK if cancelled,
 * FF_ERR_NOT_FOUND if no running scan matches the handle. */
ff_error_t ff_cancel_scan_by_id(uint64_t handle);

/* ── File search API ───────────────────────────────────────── */
typedef struct {
    size_t max_results;  /* 0 = unlimited */
    size_t max_depth;    /* 0 = unlimited */
} FFSearchOptions;

ff_error_t ff_search(const char *path, const char *query,
                     FFSearchCallback callback, void *user_data);
ff_error_t ff_search_ex(const char *path, const char *query,
                        const FFSearchOptions *options, uint64_t *out_handle,
                        FFSearchCallback callback, void *user_data);
ff_error_t ff_search_with_filters(const char *path, const char *query,
                                  const FFSearchFilters *filters,
                                  FFSearchCallback callback, void *user_data);
ff_error_t ff_search_with_filters_ex(const char *path, const char *query,
                                     const FFSearchFilters *filters,
                                     const FFSearchOptions *options,
                                     uint64_t *out_handle,
                                     FFSearchCallback callback, void *user_data);
ff_error_t ff_cancel_search_by_id(uint64_t handle);

/* ── QuickLook preview API ─────────────────────────────────── */
ff_error_t ff_get_preview_path(const char *path,
                                void (*callback)(const char *preview_path, void *user_data),
                                void *user_data);
char *ff_get_file_type(const char *path);

/* ── Directory Cache API ───────────────────────────────────── */
ff_error_t ff_cache_init(const char *db_path);
ff_error_t ff_cache_invalidate(const char *path);
ff_error_t ff_cache_get(const char *path, FFEntryCallback callback, void *user_data);
ff_error_t ff_cache_put(const char *path, const FFEntryRef *entries, size_t entry_count);

/* ── Directory Cache API (Sub-project 5) ───────────────────── */
ff_error_t ff_dir_cache_get(const char *path, FFEntryCallback callback, void *user_data);
ff_error_t ff_dir_cache_invalidate(const char *path);
ff_error_t ff_dir_cache_clear(void);

/* ── FSEvents Watcher API (Sub-project 5) ──────────────────── */
typedef void (*FSEventCallback)(const char *path, void *user_data);
ff_error_t ff_fsevents_start(const char *path, FSEventCallback callback, void *user_data);
ff_error_t ff_fsevents_stop(int32_t handle);

/* FSEvents watcher lifecycle status codes (ff_fsevents_status). */
#define FF_FSEVENTS_STATUS_STOPPED  0
#define FF_FSEVENTS_STATUS_STARTING 1
#define FF_FSEVENTS_STATUS_ACTIVE   2
#define FF_FSEVENTS_STATUS_FAILED   3

/* Returns the current FSEvents watcher lifecycle status:
 * one of the FF_FSEVENTS_STATUS_* values above. */
ff_error_t ff_fsevents_status(void);

/* ── Content Index (FTS5) API ───────────────────────────────── */

/* Content-index lifecycle status codes (ff_content_index_status). */
#define FF_CONTENT_INDEX_STATUS_EMPTY        0
#define FF_CONTENT_INDEX_STATUS_INDEXING     1
#define FF_CONTENT_INDEX_STATUS_READY        2
#define FF_CONTENT_INDEX_STATUS_ERROR        3
#define FF_CONTENT_INDEX_STATUS_CANCELLED    4
#define FF_CONTENT_INDEX_STATUS_UNAVAILABLE  5

/* Content-index build modes (ff_content_index_start). */
#define FF_CONTENT_INDEX_MODE_INCREMENTAL    0
#define FF_CONTENT_INDEX_MODE_REBUILD        1

/* Initialize the independent content index at db_path (resolved by Swift).
 * Idempotent; path is set once per process. FTS5 missing → unavailable. */
ff_error_t ff_content_index_init(const char *db_path);

/* Query the status machine; returns an FF_CONTENT_INDEX_STATUS_* value. */
int ff_content_index_status(void);

/* Start a build on a background thread. mode = FF_CONTENT_INDEX_MODE_*.
 * The cancel handle is written to *out_handle before the build starts;
 * pass NULL to ignore it. */
ff_error_t ff_content_index_start(const char *root_path, int mode,
                                  uint64_t *out_handle);

/* Cancel / pause / resume a specific build by its handle. */
ff_error_t ff_content_index_cancel(uint64_t handle);
ff_error_t ff_content_index_pause(uint64_t handle);
ff_error_t ff_content_index_resume(uint64_t handle);

/* Mark a path dirty for incremental processing (O(1), no I/O). */
ff_error_t ff_content_index_mark_dirty(const char *path);

/* Content query. Non-ready state returns FF_ERR_NOT_FOUND. */
ff_error_t ff_content_index_query(const char *query, size_t max_results,
                                  FFSearchCallback callback, void *user_data);

/* Stats JSON (status/paused/document_count/...). Free with ff_free_string. */
char *ff_content_index_stats(void);

/* ── Hybrid content retrieval (schema v2) ─────────────────── */

/* C-compatible hybrid-search hit. String fields are borrowed for the
 * duration of the callback; do not retain them after it returns. */
typedef struct {
    char *path;
    char *name;
    uint64_t size;
    int64_t modified;
    /* Fused RRF score (higher is better). */
    float score;
    /* Best cosine similarity over the document chunks (0.0 when absent). */
    float vector_score;
    /* 0-based FTS5 rank, or -1 when only the vector arm matched. */
    int64_t lexical_rank;
    /* Leading text of the best-matching chunk (borrowed). */
    char *snippet;
} FFHybridHit;

/* Callback for hybrid-search hits. */
typedef void (*FFHybridHitCallback)(const FFHybridHit *hit, void *user_data);

/* Hybrid (lexical FTS5 + local deterministic vector, RRF-fused) query.
 * Fully offline, no model file. Non-ready state returns FF_ERR_NOT_FOUND. */
ff_error_t ff_content_index_hybrid_query(const char *query, size_t max_results,
                                         FFHybridHitCallback callback,
                                         void *user_data);

/* Dimensionality of the local embedding vector (for buffer sizing). */
int ff_content_index_embedding_dim(void);

/* DB path the content index was initialized with, or NULL when uninitialized.
 * Free the returned string with ff_content_index_db_path_free. */
const char *ff_content_index_db_path(void);
void ff_content_index_db_path_free(char *p);

/* ── Batch Rename & Organize API (Sub-project 6) ─────────── */
typedef struct {
    char *original_path;
    char *new_name;
} FFRenameItem;

ff_error_t ff_batch_rename(const FFRenameItem *items, size_t item_count);
ff_error_t ff_organize_by_date(const char *path, const char *format);
ff_error_t ff_organize_by_type(const char *path);

/* ── Thumbnail Generation API (Sub-project 7) ─────────────── */
ff_error_t ff_generate_thumbnail(const char *path, uint32_t max_size,
                                   void (*callback)(const char *thumbnail_path, void *user_data),
                                   void *user_data);
ff_error_t ff_generate_thumbnails(const char **paths, size_t path_count, uint32_t max_size,
                                   void (*callback)(const char *thumbnail_path, void *user_data),
                                   void *user_data);

/* ── Error handling API ─────────────────────────────────────── */
char *ff_last_error(void);
void ff_free_string(char *s);

/* ── Settings & Configuration API (Sub-project 8) ─────────── */
char *ff_settings_load(void);
ff_error_t ff_settings_save(const char *json);
char *ff_settings_get(const char *key);
ff_error_t ff_settings_set(const char *key, const char *value);

/* ── Task Scheduler API (Sub-project 9) ───────────────────── */
typedef enum {
    FF_TASK_PRIORITY_LOW = 0,
    FF_TASK_PRIORITY_NORMAL = 1,
    FF_TASK_PRIORITY_HIGH = 2,
} ff_task_priority_t;

typedef enum {
    FF_TASK_STATUS_PENDING = 0,
    FF_TASK_STATUS_RUNNING = 1,
    FF_TASK_STATUS_COMPLETED = 2,
    FF_TASK_STATUS_FAILED = 3,
    FF_TASK_STATUS_CANCELLED = 4,
} ff_task_status_t;

typedef struct {
    char *id;
    char *name;
    char *description;
    ff_task_priority_t priority;
    ff_task_status_t status;
    double progress;
    int64_t created_at;
    int64_t started_at;
    int64_t completed_at;
} FFTaskInfo;

ff_error_t ff_task_submit(const char *name, const char *description,
                          ff_task_priority_t priority, char **out_task_id);
ff_error_t ff_task_cancel(const char *task_id);
ff_error_t ff_task_list(void (*callback)(const FFTaskInfo *task, void *user_data),
                        void *user_data);
/* Like ff_task_list, but enumerates the task *history* (tasks already
 * moved out of the active map). No Swift caller currently uses this
 * entry point; it is exported for C clients and API symmetry.
 * Callback receives the same FFTaskInfo struct with the same borrow
 * contract: pointers are valid only for the duration of the callback. */
ff_error_t ff_task_history(void (*callback)(const FFTaskInfo *task, void *user_data),
                           void *user_data);
ff_error_t ff_task_progress(const char *task_id, double *out_progress);
ff_error_t ff_task_clear_history(void);

/* ── Volume Management API (Sub-project 10) ──────────────── */
typedef struct {
    char *name;
    char *path;
    char *fs_type;
    uint64_t total_size;
    uint64_t free_size;
    uint64_t used_size;
    bool is_removable;
    bool is_ejectable;
    bool is_writable;
} FFVolumeInfo;

ff_error_t ff_volume_list(void (*callback)(const FFVolumeInfo *volume, void *user_data),
                          void *user_data);
ff_error_t ff_volume_info(const char *path, FFVolumeInfo *out_info);
ff_error_t ff_volume_health_check(const char *path, char **out_result);
ff_error_t ff_volume_eject(const char *path);
ff_error_t ff_volume_mount(const char *path, const char *options);

/* ── Utility API ────────────────────────────────────────────── */
char *ff_version_string(void);
uint64_t ff_get_system_memory(void);

/* ── Hashing API ───────────────────────────────────────────── */
ff_error_t ff_hash_file(const char *path, char **out_hash);

/* ── AI Tag Generation API ────────────────────────────────── */
/* Generate classification tags for a file based on extension/size/type.
 * Returns a heap-allocated JSON array string (e.g. [{"name":"图片","color":"#FF6B35","category":"image"}]).
 * Returns NULL on error (null path, invalid UTF-8, or file not found);
 * call ff_last_error() for details. Must be freed with ff_free_string(). */
char *ff_generate_tags(const char *path);


/* ── v0.8.1 Task 4.2 · folder_sync / archive_ops ──────────────── */
/* Compare two directory trees and return a JSON object:
 * {"entries":[{"relative_path":"a.txt","status":"left_only",
 *   "left_size":3,"right_size":null,"is_directory":false}],
 *  "summary":{"left_only":1,"right_only":0,"left_newer":0,
 *             "right_newer":0,"mismatch":0,"identical":0},
 *  "actionable":1}
 * Returns NULL on error (null/invalid path, root not a directory);
 * call ff_last_error() for details. Must be freed with ff_free_string(). */
char *ff_folder_sync_diff(const char *left, const char *right);

/* List a zip archive without extracting it (reads the central directory only).
 * Returns a heap-allocated JSON array: [{"name":"a.txt","size":5,"is_directory":false}].
 * Returns NULL on error; call ff_last_error() for details.
 * Must be freed with ff_free_string(). */
char *ff_archive_list(const char *zip_path);

/* Pack the given paths into a zip. `sources_json` is a JSON array of absolute paths
 * (e.g. ["/tmp/a.txt","/tmp/folder"]); directories are added recursively keeping
 * their relative structure. An existing destination zip is overwritten.
 * Returns the number of file entries written, or a negative error code
 * (call ff_last_error() for details). */
int32_t ff_archive_create(const char *sources_json, const char *destination);
#ifdef __cplusplus
}
#endif

#endif /* FF_FFI_H */
