// WardrobeSortModule.cpp - the native side of WardrobeSort: the nui library, built into one DLL.
// Everything else (the hook, the renderer, the shared texture cache, the Lua API) comes from the
// vendored nui source in plugin/nui. See plugin/build.sh.
#include <windows.h>

#include "host.hpp"

namespace {
// "name" is the client name nui reports in status() (15 characters at most).
nui::HostConfig const kConfig {"wardrobesort", "1.13"};
}  // namespace

BOOL WINAPI DllMain(HINSTANCE, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_DETACH) nui::host_detach();
    return TRUE;
}

extern "C" __declspec(dllexport) int __cdecl luaopen__wardrobesort(lua_State* L) {
    return nui::host_open(L, kConfig);
}
