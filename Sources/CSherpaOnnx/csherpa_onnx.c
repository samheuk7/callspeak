// Header-only target: exposes sherpa-onnx C API struct definitions to Swift.
// The library itself (libsherpa-onnx-c-api.dylib) is loaded at runtime with dlopen
// by SherpaOnnxCaptionBackend, so the app builds and runs even when it is absent.
#include "sherpa_onnx_c_api.h"
