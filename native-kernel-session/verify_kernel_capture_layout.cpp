#define WIN32_LEAN_AND_MEAN
#include <Windows.h>
#include <evntrace.h>
#include <stddef.h>
static_assert(sizeof(void*)==8,"x64");
static_assert(sizeof(WNODE_HEADER)==48,"WNODE size");
static_assert(offsetof(WNODE_HEADER,Guid)==24,"Guid");
static_assert(offsetof(WNODE_HEADER,ClientContext)==40,"Clock");
static_assert(offsetof(WNODE_HEADER,Flags)==44,"Flags");
static_assert(sizeof(EVENT_TRACE_PROPERTIES)==120,"Properties size");
static_assert(offsetof(EVENT_TRACE_PROPERTIES,BufferSize)==48,"Buffer KB");
static_assert(offsetof(EVENT_TRACE_PROPERTIES,MinimumBuffers)==52,"Min");
static_assert(offsetof(EVENT_TRACE_PROPERTIES,MaximumBuffers)==56,"Max");
static_assert(offsetof(EVENT_TRACE_PROPERTIES,MaximumFileSize)==60,"File MB");
static_assert(offsetof(EVENT_TRACE_PROPERTIES,LogFileMode)==64,"Mode");
static_assert(offsetof(EVENT_TRACE_PROPERTIES,FlushTimer)==68,"Flush");
static_assert(offsetof(EVENT_TRACE_PROPERTIES,EnableFlags)==72,"Enable");
static_assert(offsetof(EVENT_TRACE_PROPERTIES,NumberOfBuffers)==80,"Number");
static_assert(offsetof(EVENT_TRACE_PROPERTIES,FreeBuffers)==84,"Free");
static_assert(offsetof(EVENT_TRACE_PROPERTIES,EventsLost)==88,"Lost");
static_assert(offsetof(EVENT_TRACE_PROPERTIES,BuffersWritten)==92,"Written");
static_assert(offsetof(EVENT_TRACE_PROPERTIES,LogBuffersLost)==96,"Log lost");
static_assert(offsetof(EVENT_TRACE_PROPERTIES,RealTimeBuffersLost)==100,"Realtime lost");
static_assert(offsetof(EVENT_TRACE_PROPERTIES,LoggerThreadId)==104,"Thread");
static_assert(offsetof(EVENT_TRACE_PROPERTIES,LogFileNameOffset)==112,"File offset");
static_assert(offsetof(EVENT_TRACE_PROPERTIES,LoggerNameOffset)==116,"Name offset");
static_assert(EVENT_TRACE_SYSTEM_LOGGER_MODE==0x02000000,"System mode");
static_assert(EVENT_TRACE_FILE_MODE_SEQUENTIAL==1,"Sequential");
static_assert((EVENT_TRACE_FLAG_PROCESS|EVENT_TRACE_FLAG_IMAGE_LOAD|EVENT_TRACE_FLAG_NO_SYSCONFIG)==0x10000005,"Provider flags");
