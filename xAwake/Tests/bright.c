#include <CoreGraphics/CoreGraphics.h>
#include <dlfcn.h>
#include <stdio.h>
int main(void){void*l=dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",1);int(*g)(uint32_t,float*)=dlsym(l,"DisplayServicesGetBrightness");float b=-1;g(CGMainDisplayID(),&b);printf("%.2f",b);}
