#pragma once
#include <stdbool.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct ccfx_engine ccfx_engine;
typedef struct ccfx_plan ccfx_plan;
ccfx_engine *ccfx_engine_load(const char *engineJs, const char *bridgeJs, char *err, int errLen);
ccfx_plan *ccfx_plan_make(ccfx_engine *e, const char *look, int w, int h, int sw, int sh, bool hdr, int lutSize, char *err, int errLen);
bool ccfx_render(ccfx_plan *p, const void *src, void *dst, int w, int h, long rowBytes, int depth, bool premultiplied, bool linear, double strength, char *err, int errLen);
void ccfx_plan_free(ccfx_plan *p);
#ifdef __cplusplus
}
#endif
