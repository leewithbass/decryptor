#ifndef DECRYPTOR_CORE_H
#define DECRYPTOR_CORE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define CORE_OK 0
#define CORE_ERR_INVALID_ARG -1
#define CORE_ERR_IO -2
#define CORE_ERR_FORMAT -3
#define CORE_ERR_CRYPTO -4
#define CORE_ERR_UNSUPPORTED -5
#define CORE_ERR_CANCELLED -6
#define CORE_ERR_OUTPUT_EXISTS -7
#define CORE_ERR_VERIFICATION -8
#define CORE_ERR_INTERNAL -99

/**
 * Probes a local CIA / CCI / 3DS / NCCH file without loading the file into memory.
 * On success (or structured probe error), writes a UTF-8 JSON string into *result_json
 * that must be freed with core_free().
 */
int core_probe(const char* path, char** result_json);

/**
 * Creates a decryption/conversion job from a UTF-8 JSON request string.
 * On success, stores an opaque job handle in *job (must be freed with core_job_destroy()).
 */
int core_job_create(const char* request_json, void** job);

/**
 * Executes the job synchronously on the calling thread (intended for a worker isolate).
 * Returns CORE_OK on completion/skip, or a negative CORE_ERR_* code on failure/cancellation.
 */
int core_job_run(void* job);

/**
 * Thread-safe, lock-free progress query callable from another thread/isolate
 * while core_job_run() is running.
 */
int core_job_progress(void* job, uint64_t* done, uint64_t* total);

/**
 * Retrieves the UTF-8 JSON result summary after core_job_run() finishes.
 * Caller must free *result_json with core_free().
 */
int core_job_result(void* job, char** result_json);

/**
 * Thread-safe cooperative cancellation signal callable from any thread/isolate.
 */
void core_job_cancel(void* job);

/**
 * Destroys the job handle after core_job_run() has returned.
 */
void core_job_destroy(void* job);

/**
 * Frees strings allocated by core_probe() or core_job_result().
 */
void core_free(void* ptr);

#ifdef __cplusplus
}
#endif

#endif /* DECRYPTOR_CORE_H */
