#include "include/SMCReader.h"
#include <IOKit/IOKitLib.h>
#include <string.h>

enum { JMMKernelIndexSMC = 2, JMMReadBytes = 5, JMMReadKeyInfo = 9 };

typedef struct { char major, minor, build, reserved; UInt16 release; } JMMVersion;
typedef struct { UInt16 version, length; UInt32 cpu, gpu, memory; } JMMLimits;
typedef struct { UInt32 size, type; char attributes; } JMMKeyInfo;
typedef struct {
    UInt32 key;
    JMMVersion version;
    JMMLimits limits;
    JMMKeyInfo keyInfo;
    char result, status, command;
    UInt32 data32;
    UInt8 bytes[32];
} JMMKeyData;

static UInt32 JMMFourCC(const char *key) {
    return ((UInt32)(UInt8)key[0] << 24) | ((UInt32)(UInt8)key[1] << 16) | ((UInt32)(UInt8)key[2] << 8) | (UInt32)(UInt8)key[3];
}

static kern_return_t JMMCall(io_connect_t connection, JMMKeyData *input, JMMKeyData *output) {
    size_t inputSize = sizeof(JMMKeyData);
    size_t outputSize = sizeof(JMMKeyData);
    return IOConnectCallStructMethod(connection, JMMKernelIndexSMC, input, inputSize, output, &outputSize);
}

static bool JMMRead(io_connect_t connection, const char *key, JMMKeyData *value) {
    JMMKeyData input = {0};
    JMMKeyData output = {0};
    input.key = JMMFourCC(key);
    input.command = JMMReadKeyInfo;
    if (JMMCall(connection, &input, &output) != kIOReturnSuccess || output.keyInfo.size == 0 || output.keyInfo.size > sizeof(output.bytes)) return false;
    JMMKeyInfo keyInfo = output.keyInfo;
    input.keyInfo.size = keyInfo.size;
    input.command = JMMReadBytes;
    if (JMMCall(connection, &input, &output) != kIOReturnSuccess) return false;
    output.keyInfo = keyInfo;
    *value = output;
    return true;
}

static double JMMFloat(const JMMKeyData *value) {
    if (value->keyInfo.size == 1) return value->bytes[0];
    if (value->keyInfo.size == 2) {
        UInt16 raw = ((UInt16)value->bytes[0] << 8) | value->bytes[1];
        return raw / 4.0;
    }
    if (value->keyInfo.size == 4) {
        float number = 0;
        memcpy(&number, value->bytes, sizeof(float));
        return number;
    }
    return 0;
}

int JMMReadFans(double *currentRPM, double *maximumRPM, int capacity) {
    if (currentRPM == NULL || maximumRPM == NULL || capacity <= 0) return 0;
    io_iterator_t iterator = IO_OBJECT_NULL;
    io_connect_t connection = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSMC"), &iterator) != kIOReturnSuccess) return 0;
    io_object_t service = IOIteratorNext(iterator);
    IOObjectRelease(iterator);
    if (service == IO_OBJECT_NULL) return 0;
    kern_return_t openResult = IOServiceOpen(service, mach_task_self(), 0, &connection);
    IOObjectRelease(service);
    if (openResult != kIOReturnSuccess) return 0;

    JMMKeyData countValue = {0};
    if (!JMMRead(connection, "FNum", &countValue)) { IOServiceClose(connection); return 0; }
    int count = (int)countValue.bytes[0];
    int readableCount = count > capacity ? capacity : count;
    for (int index = 0; index < readableCount; index++) {
        char currentKey[5] = {'F', '0' + index, 'A', 'c', '\0'};
        char maximumKey[5] = {'F', '0' + index, 'M', 'x', '\0'};
        JMMKeyData current = {0};
        JMMKeyData maximum = {0};
        if (JMMRead(connection, currentKey, &current)) currentRPM[index] = JMMFloat(&current);
        if (JMMRead(connection, maximumKey, &maximum)) maximumRPM[index] = JMMFloat(&maximum);
    }
    IOServiceClose(connection);
    return readableCount;
}
