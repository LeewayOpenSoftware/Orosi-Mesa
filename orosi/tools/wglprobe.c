/* wglprobe.c - Orosi-Mesa 2B acceptance probe (Leeway Open Software, GPL-3.0-or-later).
 * Creates a window, picks a double-buffered RGBA pixel format with depth+stencil, creates a legacy
 * context, then a 3.3 core context through wglCreateContextAttribsARB, prints GL strings, the pixel
 * format table, resolves a few GL 2-4 entry points through wglGetProcAddress, draws one triangle and
 * reads back the centre pixel. Every result is one line "PROBE <item> <PASS|FAIL> <detail>" so the
 * COM2 capture can be scored mechanically. Build: <triple>-clang wglprobe.c -o wglprobe.exe -lopengl32 -lgdi32 -luser32 */
#include <windows.h>
#include <GL/gl.h>
#include <stdio.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>

#define WGL_CONTEXT_MAJOR_VERSION_ARB 0x2091
#define WGL_CONTEXT_MINOR_VERSION_ARB 0x2092
#define WGL_CONTEXT_FLAGS_ARB 0x2094
#define WGL_CONTEXT_PROFILE_MASK_ARB 0x9126
#define WGL_CONTEXT_CORE_PROFILE_BIT_ARB 0x00000001
#define GL_SHADING_LANGUAGE_VERSION 0x8B8C
#define GL_MAJOR_VERSION 0x821B
#define GL_MINOR_VERSION 0x821C
#define GL_NUM_EXTENSIONS 0x821D
#define GL_ARRAY_BUFFER 0x8892
#define GL_STATIC_DRAW 0x88E4
#define GL_FRAGMENT_SHADER 0x8B30
#define GL_VERTEX_SHADER 0x8B31
#define GL_COMPILE_STATUS 0x8B81
#define GL_LINK_STATUS 0x8B82

typedef HGLRC (WINAPI *PFN_CCA)(HDC, HGLRC, const int *);
typedef const char *(WINAPI *PFN_GESA)(HDC);
typedef const GLubyte *(APIENTRY *PFN_GETSTRINGI)(GLenum, GLuint);
typedef GLuint (APIENTRY *PFN_CREATESHADER)(GLenum);
typedef void (APIENTRY *PFN_SHADERSOURCE)(GLuint, GLsizei, const char *const *, const GLint *);
typedef void (APIENTRY *PFN_COMPILESHADER)(GLuint);
typedef void (APIENTRY *PFN_GETSHADERIV)(GLuint, GLenum, GLint *);
typedef GLuint (APIENTRY *PFN_CREATEPROGRAM)(void);
typedef void (APIENTRY *PFN_ATTACHSHADER)(GLuint, GLuint);
typedef void (APIENTRY *PFN_LINKPROGRAM)(GLuint);
typedef void (APIENTRY *PFN_GETPROGRAMIV)(GLuint, GLenum, GLint *);
typedef void (APIENTRY *PFN_USEPROGRAM)(GLuint);
typedef void (APIENTRY *PFN_GENBUFFERS)(GLsizei, GLuint *);
typedef void (APIENTRY *PFN_BINDBUFFER)(GLenum, GLuint);
typedef void (APIENTRY *PFN_BUFFERDATA)(GLenum, ptrdiff_t, const void *, GLenum);
typedef void (APIENTRY *PFN_GENVERTEXARRAYS)(GLsizei, GLuint *);
typedef void (APIENTRY *PFN_BINDVERTEXARRAY)(GLuint);
typedef void (APIENTRY *PFN_ENABLEVAA)(GLuint);
typedef void (APIENTRY *PFN_VAP)(GLuint, GLint, GLenum, GLboolean, GLsizei, const void *);

static int fails = 0;
static void R(const char *item, int ok, const char *fmt, ...)
{
    va_list ap; char buf[1024];
    va_start(ap, fmt); vsnprintf(buf, sizeof buf, fmt, ap); va_end(ap);
    printf("PROBE %s %s %s\n", item, ok ? "PASS" : "FAIL", buf); fflush(stdout);
    if (!ok) fails++;
}
static LRESULT CALLBACK WndProc(HWND h, UINT m, WPARAM w, LPARAM l) { return DefWindowProcA(h, m, w, l); }
static void *gp(const char *n) { void *p = (void *)wglGetProcAddress(n); if (!p) p = (void *)GetProcAddress(GetModuleHandleA("opengl32.dll"), n); return p; }

int main(int argc, char **argv)
{
    WNDCLASSA wc; HWND hwnd; HDC hdc; PIXELFORMATDESCRIPTOR pfd, got; int fmt, n, i, nd = 0, nds = 0;
    HGLRC legacy, core = NULL; PFN_CCA cca; const char *s;
    (void)argc; (void)argv;
    memset(&wc, 0, sizeof wc); wc.lpfnWndProc = WndProc; wc.hInstance = GetModuleHandleA(NULL);
    wc.lpszClassName = "wglprobe"; wc.style = CS_OWNDC; RegisterClassA(&wc);
    hwnd = CreateWindowA("wglprobe", "wglprobe", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 40, 40, 320, 240, NULL, NULL, wc.hInstance, NULL);
    R("window", hwnd != NULL, "hwnd=%p", (void *)hwnd); if (!hwnd) return 1;
    hdc = GetDC(hwnd);
    n = DescribePixelFormat(hdc, 1, sizeof got, NULL);
    R("pixelformat.count", n > 0, "%d formats", n);
    for (i = 1; i <= n; i++) {
        if (!DescribePixelFormat(hdc, i, sizeof got, &got)) continue;
        if ((got.dwFlags & PFD_SUPPORT_OPENGL) && (got.dwFlags & PFD_DOUBLEBUFFER) && got.cDepthBits >= 24) { nd++; if (got.cStencilBits >= 8) nds++; }
        if (i <= 64) printf("PFD %d flags=0x%lx type=%d color=%d depth=%d stencil=%d accel=%s\n", i, got.dwFlags, got.iPixelType, got.cColorBits, got.cDepthBits, got.cStencilBits,
                            (got.dwFlags & PFD_GENERIC_FORMAT) ? ((got.dwFlags & PFD_GENERIC_ACCELERATED) ? "generic-accel" : "generic") : "icd");
    }
    R("pixelformat.double+depth24", nd > 0, "%d formats", nd);
    R("pixelformat.double+depth24+stencil8", nds > 0, "%d formats", nds);
    memset(&pfd, 0, sizeof pfd); pfd.nSize = sizeof pfd; pfd.nVersion = 1;
    pfd.dwFlags = PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER; pfd.iPixelType = PFD_TYPE_RGBA;
    pfd.cColorBits = 32; pfd.cDepthBits = 24; pfd.cStencilBits = 8; pfd.iLayerType = PFD_MAIN_PLANE;
    fmt = ChoosePixelFormat(hdc, &pfd);
    R("choosepixelformat", fmt > 0, "fmt=%d", fmt); if (!fmt) return 1;
    DescribePixelFormat(hdc, fmt, sizeof got, &got);
    R("chosen.depth+stencil+double", got.cDepthBits >= 24 && got.cStencilBits >= 8 && (got.dwFlags & PFD_DOUBLEBUFFER), "depth=%d stencil=%d flags=0x%lx %s", got.cDepthBits, got.cStencilBits, got.dwFlags, (got.dwFlags & PFD_GENERIC_FORMAT) ? "GENERIC(not ICD)" : "ICD");
    R("setpixelformat", SetPixelFormat(hdc, fmt, &got), "gle=%lu", GetLastError());
    legacy = wglCreateContext(hdc);
    R("legacy.create", legacy != NULL, "gle=%lu", GetLastError()); if (!legacy) return 1;
    R("legacy.makecurrent", wglMakeCurrent(hdc, legacy), "gle=%lu", GetLastError());
    s = (const char *)glGetString(GL_VENDOR);   R("legacy.vendor", s != NULL, "%s", s ? s : "(null)");
    s = (const char *)glGetString(GL_RENDERER); R("legacy.renderer", s != NULL, "%s", s ? s : "(null)");
    s = (const char *)glGetString(GL_VERSION);  R("legacy.version", s != NULL, "%s", s ? s : "(null)");
    { PFN_GESA gesa = (PFN_GESA)gp("wglGetExtensionsStringARB"); const char *e = gesa ? gesa(hdc) : NULL;
      R("wgl.extensions", e != NULL, "%.300s", e ? e : "(none)");
      R("wgl.ext.create_context", e && strstr(e, "WGL_ARB_create_context"), "%s", e && strstr(e, "WGL_ARB_create_context_profile") ? "profile too" : "");
      R("wgl.ext.pixel_format", e && strstr(e, "WGL_ARB_pixel_format"), ""); }
    cca = (PFN_CCA)gp("wglCreateContextAttribsARB");
    R("getproc.wglCreateContextAttribsARB", cca != NULL, "%p", (void *)cca);
    if (cca) {
        int attrs[] = { WGL_CONTEXT_MAJOR_VERSION_ARB, 3, WGL_CONTEXT_MINOR_VERSION_ARB, 3, WGL_CONTEXT_PROFILE_MASK_ARB, WGL_CONTEXT_CORE_PROFILE_BIT_ARB, 0 };
        core = cca(hdc, NULL, attrs);
        R("core33.create", core != NULL, "gle=%lu", GetLastError());
    }
    if (core) {
        GLint maj = 0, mn = 0, nx = 0; PFN_GETSTRINGI gsi;
        wglMakeCurrent(NULL, NULL); wglDeleteContext(legacy); legacy = NULL;
        R("core33.makecurrent", wglMakeCurrent(hdc, core), "gle=%lu", GetLastError());
        s = (const char *)glGetString(GL_VERSION); R("core.version", s != NULL, "%s", s ? s : "(null)");
        s = (const char *)glGetString(GL_RENDERER); R("core.renderer", s != NULL, "%s", s ? s : "(null)");
        s = (const char *)glGetString(GL_SHADING_LANGUAGE_VERSION); R("core.glsl", s != NULL, "%s", s ? s : "(null)");
        glGetIntegerv(GL_MAJOR_VERSION, &maj); glGetIntegerv(GL_MINOR_VERSION, &mn); glGetIntegerv(GL_NUM_EXTENSIONS, &nx);
        R("core.version>=3.3", (maj > 3) || (maj == 3 && mn >= 3), "%d.%d, %d extensions", maj, mn, nx);
        gsi = (PFN_GETSTRINGI)gp("glGetStringi"); R("getproc.glGetStringi", gsi != NULL, "");
        {   const char *names[] = { "glCreateShader", "glShaderSource", "glCompileShader", "glGetShaderiv", "glCreateProgram", "glAttachShader", "glLinkProgram", "glGetProgramiv", "glUseProgram",
                                    "glGenBuffers", "glBindBuffer", "glBufferData", "glGenVertexArrays", "glBindVertexArray", "glEnableVertexAttribArray", "glVertexAttribPointer",
                                    "glGenFramebuffers", "glDrawArraysInstanced", "glGenSamplers", "glBindBufferRange", "glTexStorage2D", "glDispatchCompute", "glBindVertexBuffer" };
            int missing = 0, k; char miss[512] = "";
            for (k = 0; k < (int)(sizeof names / sizeof names[0]); k++) if (!gp(names[k])) { missing++; strncat(miss, names[k], sizeof miss - strlen(miss) - 2); strncat(miss, " ", sizeof miss - strlen(miss) - 2); }
            R("getproc.gl2-4.entrypoints", missing <= 3, "%d missing of %d: %s", missing, (int)(sizeof names / sizeof names[0]), miss); }
        {   /* one triangle through the programmable pipeline, read back the centre pixel */
            PFN_CREATESHADER cs = (PFN_CREATESHADER)gp("glCreateShader"); PFN_SHADERSOURCE ss = (PFN_SHADERSOURCE)gp("glShaderSource");
            PFN_COMPILESHADER cmp = (PFN_COMPILESHADER)gp("glCompileShader"); PFN_GETSHADERIV gsiv = (PFN_GETSHADERIV)gp("glGetShaderiv");
            PFN_CREATEPROGRAM cp = (PFN_CREATEPROGRAM)gp("glCreateProgram"); PFN_ATTACHSHADER as = (PFN_ATTACHSHADER)gp("glAttachShader");
            PFN_LINKPROGRAM lp = (PFN_LINKPROGRAM)gp("glLinkProgram"); PFN_GETPROGRAMIV gpiv = (PFN_GETPROGRAMIV)gp("glGetProgramiv");
            PFN_USEPROGRAM up = (PFN_USEPROGRAM)gp("glUseProgram"); PFN_GENBUFFERS gb = (PFN_GENBUFFERS)gp("glGenBuffers");
            PFN_BINDBUFFER bb = (PFN_BINDBUFFER)gp("glBindBuffer"); PFN_BUFFERDATA bd = (PFN_BUFFERDATA)gp("glBufferData");
            PFN_GENVERTEXARRAYS gva = (PFN_GENVERTEXARRAYS)gp("glGenVertexArrays"); PFN_BINDVERTEXARRAY bva = (PFN_BINDVERTEXARRAY)gp("glBindVertexArray");
            PFN_ENABLEVAA eva = (PFN_ENABLEVAA)gp("glEnableVertexAttribArray"); PFN_VAP vap = (PFN_VAP)gp("glVertexAttribPointer");
            if (cs && ss && cmp && gsiv && cp && as && lp && gpiv && up && gb && bb && bd && gva && bva && eva && vap) {
                const char *vs = "#version 330 core\nlayout(location=0) in vec2 p; void main(){ gl_Position = vec4(p,0,1); }\n";
                const char *fs = "#version 330 core\nout vec4 c; void main(){ c = vec4(0.0,1.0,0.0,1.0); }\n";
                float tri[6] = { -0.9f, -0.9f, 0.9f, -0.9f, 0.0f, 0.9f }; GLuint v, f, prg, vbo, vao; GLint ok = 0; unsigned char px[4] = { 0, 0, 0, 0 };
                v = cs(GL_VERTEX_SHADER); ss(v, 1, &vs, NULL); cmp(v); gsiv(v, GL_COMPILE_STATUS, &ok); R("glsl330.vs.compile", ok, "");
                f = cs(GL_FRAGMENT_SHADER); ss(f, 1, &fs, NULL); cmp(f); gsiv(f, GL_COMPILE_STATUS, &ok); R("glsl330.fs.compile", ok, "");
                prg = cp(); as(prg, v); as(prg, f); lp(prg); gpiv(prg, GL_LINK_STATUS, &ok); R("glsl330.link", ok, "");
                gva(1, &vao); bva(vao); gb(1, &vbo); bb(GL_ARRAY_BUFFER, vbo); bd(GL_ARRAY_BUFFER, sizeof tri, tri, GL_STATIC_DRAW);
                eva(0); vap(0, 2, GL_FLOAT, GL_FALSE, 0, 0);
                glViewport(0, 0, 300, 200); glClearColor(1.0f, 0.0f, 0.0f, 1.0f); glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
                up(prg); glDrawArrays(GL_TRIANGLES, 0, 3); glFinish();
                glReadPixels(150, 90, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, px);
                R("draw.triangle.centre.green", px[1] > 200 && px[0] < 50, "rgba=%u,%u,%u,%u glerror=0x%x", px[0], px[1], px[2], px[3], glGetError());
                px[0] = px[1] = px[2] = px[3] = 0;
                glReadPixels(2, 2, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, px);
                R("draw.corner.red", px[0] > 200 && px[1] < 50, "rgba=%u,%u,%u,%u glerror=0x%x", px[0], px[1], px[2], px[3], glGetError());
                R("swapbuffers", SwapBuffers(hdc), "gle=%lu", GetLastError());
                Sleep(argc > 1 ? (DWORD)atoi(argv[1]) : 1500); /* leave the triangle on screen for the screendump; argv[1] = ms */
            } else R("draw.entrypoints", 0, "programmable-pipeline entry points missing");
        }
        wglMakeCurrent(NULL, NULL); wglDeleteContext(core);
    } else if (legacy) { wglMakeCurrent(NULL, NULL); wglDeleteContext(legacy); }
    ReleaseDC(hwnd, hdc); DestroyWindow(hwnd);
    printf("PROBE SUMMARY %s %d failures\n", fails ? "FAIL" : "PASS", fails);
    return fails ? 2 : 0;
}
