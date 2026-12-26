#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
void *local_voice_create(const char *file);
void local_voice_free(void *model);
int32_t local_voice_read(void *model, const float *pcm, int32_t count, char *out, int32_t capacity);
#ifdef __cplusplus
}
#endif
