#define WIN32_LEAN_AND_MEAN
#include <Windows.h>
#include <evntrace.h>
#include <stddef.h>
static_assert(sizeof(void*) == 8, "x64 only");
static_assert(sizeof(TRACE_LOGFILE_HEADER) == 280, "header size");
static_assert(sizeof(EVENT_TRACE_LOGFILEW) == 448, "logfile size");
static_assert(offsetof(TRACE_LOGFILE_HEADER, EndTime) == 16, "EndTime");
static_assert(offsetof(TRACE_LOGFILE_HEADER, LogFileMode) == 32, "LogFileMode");
static_assert(offsetof(TRACE_LOGFILE_HEADER, BuffersWritten) == 36, "BuffersWritten");
static_assert(offsetof(TRACE_LOGFILE_HEADER, PointerSize) == 44, "PointerSize");
static_assert(offsetof(TRACE_LOGFILE_HEADER, EventsLost) == 48, "EventsLost");
static_assert(offsetof(TRACE_LOGFILE_HEADER, StartTime) == 264, "StartTime");
static_assert(offsetof(TRACE_LOGFILE_HEADER, BuffersLost) == 276, "BuffersLost");
static_assert(offsetof(EVENT_TRACE_LOGFILEW, BuffersRead) == 24, "BuffersRead");
static_assert(offsetof(EVENT_TRACE_LOGFILEW, ProcessTraceMode) == 28, "ProcessTraceMode");
static_assert(offsetof(EVENT_TRACE_LOGFILEW, LogfileHeader) == 120, "LogfileHeader");
static_assert(offsetof(EVENT_TRACE_LOGFILEW, BufferCallback) == 400, "BufferCallback");
static_assert(offsetof(EVENT_TRACE_LOGFILEW, BufferSize) == 408, "BufferSize");
static_assert(offsetof(EVENT_TRACE_LOGFILEW, Filled) == 412, "Filled");
static_assert(offsetof(EVENT_TRACE_LOGFILEW, EventRecordCallback) == 424, "EventRecordCallback");
static_assert(offsetof(EVENT_TRACE_LOGFILEW, IsKernelTrace) == 432, "IsKernelTrace");
static_assert(offsetof(EVENT_TRACE_LOGFILEW, Context) == 440, "Context");
