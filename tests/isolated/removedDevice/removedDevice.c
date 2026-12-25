#include "removedDevice.h"
#define COBJMACROS
#include <windows.h>
#include <d3d12.h>

int32_t removeDeviceOf(uint64_t resource) {
	ID3D12Device5 *device = NULL;
	if (FAILED(ID3D12Resource_GetDevice((ID3D12Resource *)(uintptr_t)resource, &IID_ID3D12Device5, (void **)&device))) return 0;
	ID3D12Device5_RemoveDevice(device);
	ID3D12Device5_Release(device);
	return 1;
}

int32_t eventIsSetWithin(uint64_t event, uint32_t milliseconds) {
	return WaitForSingleObject((HANDLE)(uintptr_t)event, milliseconds) == WAIT_OBJECT_0;
}
