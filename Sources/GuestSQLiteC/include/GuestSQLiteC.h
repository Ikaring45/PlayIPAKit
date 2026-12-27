#ifndef PLAYIPAKIT_GUEST_SQLITE_C_H
#define PLAYIPAKIT_GUEST_SQLITE_C_H

#if defined(_WIN32)
#include <winsqlite/winsqlite3.h>
#else
#include <sqlite3.h>
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* For a fresh :memory: connection. Close the database on initialization
 * failure. Keep the guard alive until the last statement and connection close. */
void *pg_guard_create(sqlite3 *db);
void pg_guard_reset(void *state);
void pg_guard_free(void *state);

int pg_bind_text(sqlite3_stmt *stmt, int slot, const char *text, int bytes);
int pg_bind_blob(sqlite3_stmt *stmt, int slot, const void *data, int bytes);

#ifdef __cplusplus
}
#endif
#endif
