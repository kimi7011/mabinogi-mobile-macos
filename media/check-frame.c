/* Read silent test stripes through Unity's Media Foundation / DXGI path. */
#define COBJMACROS
#include <initguid.h>
#include <windows.h>
#include <d3d11.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <stdio.h>

#define CHECK(call) do { HRESULT hr = (call); if (FAILED(hr)) { \
    fprintf(stderr, "%s failed: %#lx\n", #call, hr); return 1; } } while (0)

static int check_frame(IMFSample *sample, UINT width, UINT height)
{
    IMFMediaBuffer *buffer;
    IMFDXGIBuffer *dxgi;
    IDXGIResource *resource;
    HANDLE shared = NULL;
    DWORD length;
    IMF2DBuffer2 *surface;
    BYTE *data, *start;
    LONG pitch;

    CHECK(IMFSample_GetBufferByIndex(sample, 0, &buffer));
    CHECK(IMFMediaBuffer_QueryInterface(buffer, &IID_IMFDXGIBuffer, (void **)&dxgi));
    CHECK(IMFDXGIBuffer_GetResource(dxgi, &IID_IDXGIResource, (void **)&resource));
    CHECK(IDXGIResource_GetSharedHandle(resource, &shared));
    if (!shared) return 1;
    IDXGIResource_Release(resource);
    IMFDXGIBuffer_Release(dxgi);

    /* A read-only lock avoids a redundant GPU upload during teardown. */
    CHECK(IMFMediaBuffer_QueryInterface(buffer, &IID_IMF2DBuffer2, (void **)&surface));
    CHECK(IMF2DBuffer2_Lock2DSize(surface, MF2DBuffer_LockFlags_Read, &data, &pitch, &start, &length));
    if (pitch < (LONG)width * 4 || data != start || (UINT64)pitch * height > length) return 1;
    for (UINT y = 0; y < height; ++y) {
        const BYTE *row = data + y * pitch;
        for (UINT channel = 0; channel < 3; ++channel) {
            if (row[8 * 4 + channel] > 24 || row[64 * 4 + channel] < 230 ||
                    row[(width - 16) * 4 + channel] > 24) {
                fprintf(stderr, "Misaligned stripe at %ux%u row %u\n", width, height, y);
                return 1;
            }
        }
    }
    CHECK(IMF2DBuffer2_Unlock2D(surface));
    IMF2DBuffer2_Release(surface);
    IMFMediaBuffer_Release(buffer);
    return 0;
}

int wmain(int argc, wchar_t **argv)
{
    ID3D11Device *device;
    IMFDXGIDeviceManager *manager;
    IMFSourceReader *reader;
    IMFAttributes *attributes;
    IMFMediaType *type;
    UINT token;
    DWORD video = MF_SOURCE_READER_FIRST_VIDEO_STREAM;

    if (argc != 4) return 2;
    UINT width = _wtoi(argv[2]), height = _wtoi(argv[3]);
    if (width < 128 || width > 4096 || !height || height > 2160) return 2;
    CHECK(CoInitializeEx(NULL, COINIT_MULTITHREADED));
    CHECK(MFStartup(MF_VERSION, MFSTARTUP_FULL));
    CHECK(D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL,
            D3D11_CREATE_DEVICE_BGRA_SUPPORT | D3D11_CREATE_DEVICE_VIDEO_SUPPORT,
            NULL, 0, D3D11_SDK_VERSION, &device, NULL, NULL));
    CHECK(MFCreateDXGIDeviceManager(&token, &manager));
    CHECK(IMFDXGIDeviceManager_ResetDevice(manager, (IUnknown *)device, token));
    CHECK(MFCreateAttributes(&attributes, 4));
    CHECK(IMFAttributes_SetUnknown(attributes, &MF_SOURCE_READER_D3D_MANAGER, (IUnknown *)manager));
    CHECK(IMFAttributes_SetUINT32(attributes, &MF_SOURCE_READER_ENABLE_ADVANCED_VIDEO_PROCESSING, TRUE));
    CHECK(IMFAttributes_SetUINT32(attributes, &MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS, TRUE));
    CHECK(IMFAttributes_SetUINT32(attributes, &MF_SOURCE_READER_D3D11_BIND_FLAGS, D3D11_BIND_SHADER_RESOURCE));
    CHECK(MFCreateSourceReaderFromURL(argv[1], attributes, &reader));
    CHECK(MFCreateMediaType(&type));
    CHECK(IMFMediaType_SetGUID(type, &MF_MT_MAJOR_TYPE, &MFMediaType_Video));
    CHECK(IMFMediaType_SetGUID(type, &MF_MT_SUBTYPE, &MFVideoFormat_ARGB32));
    CHECK(IMFSourceReader_SetCurrentMediaType(reader, video, NULL, type));
    for (int frame = 0; frame < 3; ++frame) {
        IMFSample *sample = NULL;
        DWORD flags;
        CHECK(IMFSourceReader_ReadSample(reader, video, 0, NULL, &flags, NULL, &sample));
        if (!sample || check_frame(sample, width, height)) return 1;
        IMFSample_Release(sample);
    }
    IMFMediaType_Release(type);
    IMFSourceReader_Release(reader);
    IMFAttributes_Release(attributes);
    CHECK(MFShutdown());
    IMFDXGIDeviceManager_Release(manager);
    ID3D11Device_Release(device);
    CoUninitialize();
    printf("PASS: %ux%u, three aligned frames with shared textures\n", width, height);
    return 0;
}
