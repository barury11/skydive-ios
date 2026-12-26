#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
void *local_ai_load(const char *file);
void local_ai_free(void *engine);
// A request owns its cancellation flag. Cancelling one utterance cannot stop the next.
void *local_ai_request(void);
void local_ai_cancel(void *request);
void local_ai_finish(void *request);
int32_t local_ai_run(void *engine, void *request, const char *system, const char *user,
                     const char *grammar, int32_t limit, char *out, int32_t capacity);
#ifdef __cplusplus
}
#endif
