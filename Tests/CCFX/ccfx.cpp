#include "include/ccfx.h"
#include "cfx_engine.h"
#include "cfx_plan.h"
#include <cstring>
struct ccfx_engine { std::shared_ptr<cfx::Engine> e; };
struct ccfx_plan { std::shared_ptr<cfx::Plan> p; };
static void put(const std::string &s, char *err, int n) { if (err && n > 0) { strncpy(err, s.c_str(), n - 1); err[n - 1] = 0; } }
extern "C" ccfx_engine *ccfx_engine_load(const char *a, const char *b, char *err, int n) { std::string e; auto p = cfx::Engine::load(a, b, e); if (!p) { put(e, err, n); return nullptr; } return new ccfx_engine{p}; }
extern "C" ccfx_plan *ccfx_plan_make(ccfx_engine *e, const char *look, int w, int h, int sw, int sh, bool hdr, int lut, char *err, int n) { cfx::CompileOptions o; o.width = w; o.height = h; o.sourceWidth = sw; o.sourceHeight = sh; o.hdr = hdr; o.lutSize = lut; std::string s; auto p = cfx::buildPlan(e->e, look, o, s); if (!p) { put(s, err, n); return nullptr; } return new ccfx_plan{p}; }
extern "C" bool ccfx_render(ccfx_plan *p, const void *src, void *dst, int w, int h, long rb, int depth, bool pre, bool lin, double strength, char *err, int n) {
  cfx::PixelBuffer a, b; a.data = const_cast<void *>(src); a.width = w; a.height = h; a.rowBytes = rb; a.fmt.depth = depth; a.fmt.premultiplied = pre; a.fmt.linear = lin; a.fmt.maxValue = depth == 32 ? 1 : (depth == 16 ? 65535 : 255); b = a; b.data = dst;
  cfx::RenderOptions o; o.strength = strength; o.dither = false; o.keepOverRange = true; std::string s; bool ok = cfx::renderPlan(*p->p, a, b, o, s); if (!ok) put(s, err, n); return ok; }
extern "C" void ccfx_plan_free(ccfx_plan *p) { delete p; }
