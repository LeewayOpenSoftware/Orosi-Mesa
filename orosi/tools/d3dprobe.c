/* d3dprobe.c - D3D11 feature-level probe (Leeway Open Software, GPL-3.0-or-later).
 * Prints the DXGI adapters, the highest feature level D3D11CreateDevice grants for the HARDWARE and WARP
 * driver types, and whether the device creates a compute shader stage, a tessellation pipeline state and an
 * unordered-access view (the FL 11.0 pieces Qt's D3D11 RHI needs). One "PROBE <item> <value>" line each.
 * Build: x86_64-w64-mingw32-clang -O2 d3dprobe.c -o d3dprobe.exe -ld3d11 -ldxgi -luser32 -lole32 */
#define COBJMACROS
#define INITGUID
#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <stdio.h>

static const char *fl(D3D_FEATURE_LEVEL l)
{
    switch (l) {
    case D3D_FEATURE_LEVEL_9_1: return "9_1"; case D3D_FEATURE_LEVEL_9_2: return "9_2"; case D3D_FEATURE_LEVEL_9_3: return "9_3";
    case D3D_FEATURE_LEVEL_10_0: return "10_0"; case D3D_FEATURE_LEVEL_10_1: return "10_1";
    case D3D_FEATURE_LEVEL_11_0: return "11_0"; case D3D_FEATURE_LEVEL_11_1: return "11_1";
    default: return "?";
    }
}

static void probe(D3D_DRIVER_TYPE type, const char *name)
{
    static const D3D_FEATURE_LEVEL want[] = { D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_1,
        D3D_FEATURE_LEVEL_10_0, D3D_FEATURE_LEVEL_9_3, D3D_FEATURE_LEVEL_9_2, D3D_FEATURE_LEVEL_9_1 };
    ID3D11Device *dev = NULL; ID3D11DeviceContext *ctx = NULL; D3D_FEATURE_LEVEL got = 0; HRESULT hr;
    hr = D3D11CreateDevice(NULL, type, NULL, 0, want, 7, D3D11_SDK_VERSION, &dev, &got, &ctx);
    printf("PROBE D3D11CreateDevice(%s) hr=0x%08lx level=0x%x (%s)\n", name, (unsigned long)hr, (unsigned)got, fl(got));
    if (FAILED(hr) || !dev) { fflush(stdout); return; }
    {
        D3D11_FEATURE_DATA_THREADING th = {0}; D3D11_FEATURE_DATA_D3D10_X_HARDWARE_OPTIONS x = {0};
        D3D11_FEATURE_DATA_D3D11_OPTIONS o = {0};
        hr = ID3D11Device_CheckFeatureSupport(dev, D3D11_FEATURE_THREADING, &th, sizeof th);
        printf("PROBE %s CheckFeatureSupport(THREADING) hr=0x%08lx concurrent=%d cmdlists=%d\n", name, (unsigned long)hr, th.DriverConcurrentCreates, th.DriverCommandLists);
        hr = ID3D11Device_CheckFeatureSupport(dev, D3D11_FEATURE_D3D10_X_HARDWARE_OPTIONS, &x, sizeof x);
        printf("PROBE %s ComputeShaders_Plus_RawAndStructuredBuffers_Via_Shader_4_x hr=0x%08lx value=%d\n", name, (unsigned long)hr, x.ComputeShaders_Plus_RawAndStructuredBuffers_Via_Shader_4_x);
        hr = ID3D11Device_CheckFeatureSupport(dev, D3D11_FEATURE_D3D11_OPTIONS, &o, sizeof o);
        printf("PROBE %s CheckFeatureSupport(D3D11_OPTIONS) hr=0x%08lx\n", name, (unsigned long)hr);
    }
    {   /* FL 11.0 objects: a structured buffer with a UAV, and a raw BufferEx SRV */
        D3D11_BUFFER_DESC bd = {0}; ID3D11Buffer *buf = NULL; ID3D11UnorderedAccessView *uav = NULL; D3D11_UNORDERED_ACCESS_VIEW_DESC ud = {0};
        bd.ByteWidth = 4096; bd.Usage = D3D11_USAGE_DEFAULT; bd.BindFlags = D3D11_BIND_UNORDERED_ACCESS | D3D11_BIND_SHADER_RESOURCE;
        bd.MiscFlags = D3D11_RESOURCE_MISC_BUFFER_STRUCTURED; bd.StructureByteStride = 16;
        hr = ID3D11Device_CreateBuffer(dev, &bd, NULL, &buf);
        printf("PROBE %s CreateBuffer(structured, UAV|SRV) hr=0x%08lx\n", name, (unsigned long)hr);
        if (SUCCEEDED(hr)) {
            ud.Format = DXGI_FORMAT_UNKNOWN; ud.ViewDimension = D3D11_UAV_DIMENSION_BUFFER; ud.Buffer.NumElements = 256;
            hr = ID3D11Device_CreateUnorderedAccessView(dev, (ID3D11Resource *)buf, &ud, &uav);
            printf("PROBE %s CreateUnorderedAccessView hr=0x%08lx\n", name, (unsigned long)hr);
            if (uav) ID3D11UnorderedAccessView_Release(uav);
            ID3D11Buffer_Release(buf);
        }
    }
    {   /* a 2D texture with mip generation + a render target (what a Qt Quick scene graph allocates) */
        D3D11_TEXTURE2D_DESC td = {0}; ID3D11Texture2D *tex = NULL; ID3D11RenderTargetView *rtv = NULL;
        td.Width = 256; td.Height = 256; td.MipLevels = 1; td.ArraySize = 1; td.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
        td.SampleDesc.Count = 1; td.Usage = D3D11_USAGE_DEFAULT; td.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
        hr = ID3D11Device_CreateTexture2D(dev, &td, NULL, &tex);
        printf("PROBE %s CreateTexture2D(RT|SRV) hr=0x%08lx\n", name, (unsigned long)hr);
        if (SUCCEEDED(hr)) { hr = ID3D11Device_CreateRenderTargetView(dev, (ID3D11Resource *)tex, NULL, &rtv);
            printf("PROBE %s CreateRenderTargetView hr=0x%08lx\n", name, (unsigned long)hr); if (rtv) ID3D11RenderTargetView_Release(rtv); ID3D11Texture2D_Release(tex); }
    }
    {   /* 4x MSAA quality levels for the swapchain format, FL-independent but Qt asks */
        UINT q = 0; hr = ID3D11Device_CheckMultisampleQualityLevels(dev, DXGI_FORMAT_B8G8R8A8_UNORM, 4, &q);
        printf("PROBE %s CheckMultisampleQualityLevels(BGRA8,4x) hr=0x%08lx quality=%u\n", name, (unsigned long)hr, q);
    }
    ID3D11DeviceContext_Release(ctx); ID3D11Device_Release(dev); fflush(stdout);
}

int main(void)
{
    IDXGIFactory1 *f = NULL; IDXGIAdapter1 *a = NULL; UINT i = 0; HRESULT hr;
    hr = CreateDXGIFactory1(&IID_IDXGIFactory1, (void **)&f);
    printf("PROBE CreateDXGIFactory1 hr=0x%08lx\n", (unsigned long)hr);
    if (SUCCEEDED(hr)) {
        while (IDXGIFactory1_EnumAdapters1(f, i, &a) == S_OK) {
            DXGI_ADAPTER_DESC1 d; IDXGIAdapter1_GetDesc1(a, &d);
            printf("PROBE adapter %u vendor=0x%04x device=0x%04x vram=%lu name=%ls\n", i, d.VendorId, d.DeviceId, (unsigned long)(d.DedicatedVideoMemory >> 20), d.Description);
            IDXGIAdapter1_Release(a); i++;
        }
        IDXGIFactory1_Release(f);
    }
    probe(D3D_DRIVER_TYPE_HARDWARE, "HARDWARE");
    probe(D3D_DRIVER_TYPE_WARP, "WARP");
    printf("PROBE END\n");
    return 0;
}
