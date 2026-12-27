#include "include/GuestSQLiteC.h"
#include <stdlib.h>

#ifndef SQLITE_CALLBACK
#define SQLITE_CALLBACK
#endif

typedef struct {
    unsigned remaining;
} GuestGuard;

void pg_guard_reset(void *state) {
    if (state) ((GuestGuard *)state)->remaining = 2000;
}

void pg_guard_free(void *state) {
    free(state);
}

/* SQLite polls this every thousand virtual machine instructions. */
static int SQLITE_CALLBACK progress(void *state) {
    GuestGuard *guard = (GuestGuard *)state;
    if (!guard->remaining) return 1;
    --guard->remaining;
    return 0;
}

static int matches(const char *value, const char *const *names) {
    if (!value) return 0;
    for (; *names; ++names) {
        if (sqlite3_stricmp(value, *names) == 0) return 1;
    }
    return 0;
}

static int allow_pragma(const char *name, const char *argument) {
    /* A pragma argument can also be a table or index name. */
    static const char *const operations[] = {
        "table_info", "table_xinfo", "table_list", "index_list", "index_info",
        "index_xinfo", "foreign_key_check", "foreign_key_list", "integrity_check",
        "quick_check", "foreign_keys", "defer_foreign_keys", "user_version",
        "application_id", "encoding", "auto_vacuum", "incremental_vacuum",
        "recursive_triggers", "legacy_alter_table", "secure_delete",
        "synchronous", "fullfsync", "checkpoint_fullfsync", "journal_mode",
        "locking_mode", "wal_checkpoint", "wal_autocheckpoint",
        "journal_size_limit", "query_only", "read_uncommitted", "optimize",
        "analysis_limit", "busy_timeout", "cache_size", "cache_spill", NULL
    };
    static const char *const queries[] = {
        "collation_list", "compile_options", "database_list", "data_version",
        "freelist_count", "function_list", "max_page_count", "mmap_size",
        "module_list", "page_count", "page_size", "pragma_list", "schema_version",
        "temp_store", "trusted_schema", NULL
    };
    if (matches(name, operations)) return 1;
    if (!argument) return matches(name, queries);
    if (name && sqlite3_stricmp(name, "temp_store") == 0)
        return sqlite3_stricmp(argument, "memory") == 0 || sqlite3_stricmp(argument, "2") == 0;
    return 0;
}

static int SQLITE_CALLBACK authorize(void *state, int action, const char *first,
                                     const char *second, const char *schema,
                                     const char *origin) {
    (void)state;
    (void)schema;
    (void)origin;
    static const char *const blocked[] = {
        "load_extension", "readfile", "writefile", "edit", "fts3_tokenizer",
        "sqlite_readfile", "sqlite_writefile", "sqlite_serialize",
        "sqlite_deserialize", "sqlite_dbpage", "sqlite_dbdata",
        "sqlite_dbptr", "sqlite_offset", "sqlite3_file_control",
        "zipfile", "eval", "shell", "system", NULL
    };
    switch (action) {
        case SQLITE_ATTACH:
        case SQLITE_DETACH:
        case SQLITE_CREATE_VTABLE:
        case SQLITE_DROP_VTABLE:
            return SQLITE_DENY;
        case SQLITE_PRAGMA:
            return allow_pragma(first, second) ? SQLITE_OK : SQLITE_DENY;
        case SQLITE_FUNCTION:
            return !second || matches(second, blocked) ? SQLITE_DENY : SQLITE_OK;
        default:
            return SQLITE_OK;
    }
}

void *pg_guard_create(sqlite3 *db) {
    if (!db) return NULL;
    const char *filename = sqlite3_db_filename(db, "main");
    if (filename && *filename) return NULL;

    static const int limits[][2] = {
        { SQLITE_LIMIT_LENGTH, 1024 * 1024 },
        { SQLITE_LIMIT_SQL_LENGTH, 256 * 1024 },
        { SQLITE_LIMIT_COLUMN, 256 },
        { SQLITE_LIMIT_EXPR_DEPTH, 100 },
        { SQLITE_LIMIT_COMPOUND_SELECT, 32 },
        { SQLITE_LIMIT_VDBE_OP, 50000 },
        { SQLITE_LIMIT_FUNCTION_ARG, 64 },
        { SQLITE_LIMIT_ATTACHED, 0 },
        { SQLITE_LIMIT_LIKE_PATTERN_LENGTH, 1024 },
        { SQLITE_LIMIT_VARIABLE_NUMBER, 1024 },
        { SQLITE_LIMIT_TRIGGER_DEPTH, 16 },
        { SQLITE_LIMIT_WORKER_THREADS, 0 }
    };
    for (size_t i = 0; i < sizeof(limits) / sizeof(limits[0]); ++i)
        sqlite3_limit(db, limits[i][0], limits[i][1]);

#ifdef SQLITE_DBCONFIG_DEFENSIVE
    if (sqlite3_db_config(db, SQLITE_DBCONFIG_DEFENSIVE, 1, (int *)0) != SQLITE_OK) return NULL;
#endif
#ifdef SQLITE_DBCONFIG_TRUSTED_SCHEMA
    if (sqlite3_db_config(db, SQLITE_DBCONFIG_TRUSTED_SCHEMA, 0, (int *)0) != SQLITE_OK) return NULL;
#endif
    if (sqlite3_exec(db, "PRAGMA temp_store=MEMORY;"
                        "PRAGMA main.max_page_count=2048;"
                        "PRAGMA temp.max_page_count=2048;", NULL, NULL, NULL) != SQLITE_OK) return NULL;
    if (sqlite3_set_authorizer(db, authorize, NULL) != SQLITE_OK) return NULL;
    GuestGuard *guard = (GuestGuard *)malloc(sizeof(*guard));
    if (!guard) return NULL;
    pg_guard_reset(guard);
    sqlite3_progress_handler(db, 1000, progress, guard);
    return guard;
}

int pg_bind_text(sqlite3_stmt *stmt, int slot, const char *text, int bytes) {
    return sqlite3_bind_text(stmt, slot, text, bytes, SQLITE_TRANSIENT);
}

int pg_bind_blob(sqlite3_stmt *stmt, int slot, const void *data, int bytes) {
    if (bytes < 0) return SQLITE_MISUSE;
    return sqlite3_bind_blob(stmt, slot, data, bytes, SQLITE_TRANSIENT);
}
