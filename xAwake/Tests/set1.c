#include <IOKit/IOKitLib.h>
#include <IOKit/pwr_mgt/IOPMLibDefs.h>
int main(void){io_connect_t c;IOServiceOpen(IOServiceGetMatchingService(0,IOServiceMatching("IOPMrootDomain")),mach_task_self(),0,&c);uint64_t v=1;return IOConnectCallScalarMethod(c,kPMSetClamshellSleepState,&v,1,0,0);}
