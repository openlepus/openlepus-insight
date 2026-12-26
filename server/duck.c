// DuckDB 1.5.6 ABI. Only the event loop touches MoonBit values. A job owns a
// copy of its input and one connection until the event loop joins it.
#include "moonbit.h"
#include "../.local/storage/duckdb.h"
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static duckdb_database db;
static duckdb_connection conn[3];
typedef struct {
    pthread_t thread;
    int lane;
    atomic_int done;
    unsigned char *buf, *end;
    char *answer;
} Job;

void history_close(void) {
    for (int i = 0; i < 3; i++)
        if (conn[i]) duckdb_disconnect(&conn[i]);
    if (db) duckdb_close(&db);
}

static int init(char *path) {
    if (db || duckdb_open(path, &db)) return -1;
    for (int i = 0; i < 3; i++)
        if (duckdb_connect(db, &conn[i])) {
            history_close();
            return -1;
        }
    return 0;
}

// The trusted MoonBit encoder sends a NUL-terminated SQL statement, then
// zero or more table names and tagged appender cells, then the commit SQL.
static char *string_arg(unsigned char **p, unsigned char *end) {
    char *s = (char *)*p;
    unsigned char *stop = memchr(*p, 0, end - *p);
    if (!stop) return NULL;
    *p = stop + 1;
    return s;
}

static int append(duckdb_connection c, char *table, unsigned char **p,
                  unsigned char *end) {
    duckdb_appender a = NULL;
    int err = duckdb_appender_create(c, NULL, table, &a);
    while (!err && *p < end) {
        int tag = *(*p)++;
        if (!tag) return duckdb_appender_destroy(&a);
        if (tag == 1) {
            uint64_t x;
            if (end - *p < 8) break;
            memcpy(&x, *p, 8);
            *p += 8;
            err = duckdb_append_uint64(a, x);
        } else if (tag == 2) {
            char *s = string_arg(p, end);
            if (!s) break;
            err = duckdb_append_varchar(a, s);
        } else if (tag == 3) err = duckdb_append_null(a);
        else if (tag == 4) err = duckdb_appender_end_row(a);
        else break;
    }
    if (a) duckdb_appender_destroy(&a);
    return -1;
}

static int execute(Job *job) {
    unsigned char *p = job->buf;
    char *sql = string_arg(&p, job->end);
    if (!sql) return -1;
    if (job->lane == 3) return init(sql);
    duckdb_connection c = conn[job->lane];
    if (!c) return -1;
    if (p < job->end) {
        if (duckdb_query(c, sql, NULL)) goto rollback;
        for (;;) {
            char *table = string_arg(&p, job->end);
            if (!table) goto rollback;
            if (!*table) break;
            if (append(c, table, &p, job->end)) goto rollback;
        }
        sql = string_arg(&p, job->end);
        if (!sql) goto rollback;
    }
    duckdb_result result;
    int err = duckdb_query(c, sql, &result);
    if (err) fprintf(stderr, "history: %.240s\n", duckdb_result_error(&result));
    if (!err && duckdb_row_count(&result)) {
        char *s = duckdb_value_varchar(&result, 0, 0);
        if (s && strlen(s) <= 8388608) job->answer = strdup(s);
        else if (s) err = 1;
        duckdb_free(s);
    }
    duckdb_destroy_result(&result);
    if (!err) return 0;
rollback:
    duckdb_query(c, "ROLLBACK", NULL);
    return -1;
}

static void *worker(void *arg) {
    Job *job = arg;
    int rc = execute(job);
    atomic_store(&job->done, rc ? -1 : 1);
    return NULL;
}

int64_t history_start(int lane, moonbit_bytes_t input) {
    size_t n = Moonbit_array_length(input);
    Job *job = calloc(1, sizeof(Job) + n);
    if (!job) return 0;
    atomic_init(&job->done, 0);
    job->lane = lane;
    job->buf = (unsigned char *)(job + 1);
    job->end = job->buf + n;
    memcpy(job->buf, input, n);
    if (pthread_create(&job->thread, NULL, worker, job)) {
        free(job);
        return 0;
    }
    return (intptr_t)job;
}

int history_poll(int64_t id) {
    Job *job = (Job *)(intptr_t)id;
    return atomic_load(&job->done);
}

void history_interrupt(int lane) {
    if (conn[lane]) duckdb_interrupt(conn[lane]);
}

moonbit_bytes_t history_join(int64_t id) {
    Job *job = (Job *)(intptr_t)id;
    pthread_join(job->thread, NULL);
    int len = job->answer ? strlen(job->answer) : 0;
    moonbit_bytes_t out = moonbit_make_bytes_raw(len);
    if (len) memcpy(out, job->answer, len);
    free(job->answer);
    free(job);
    return out;
}
