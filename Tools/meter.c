#include <stdlib.h>
#include <stdio.h>
#include <libproc.h>
#include <sys/resource.h>
#include <mach/mach_time.h>
#include <unistd.h>
#include <string.h>
#include <time.h>
#include <errno.h>
typedef struct rusage_info_v6 Sample;
static int readProc(int pid,Sample *s) {
    if(proc_pid_rusage(pid,RUSAGE_INFO_V6,(rusage_info_t *)s)<0){perror("proc_pid_rusage");return 1;}
    return 0;
}
int main(int argc,char **argv) {
    if(argc<4 || argc>9) return 2;
    mach_timebase_info_data_t info;
    mach_timebase_info(&info);
    double scale=(double)info.numer/info.denom,mb=1024*1024.;
    int rep=atoi(argv[1]),interval=atoi(argv[2]);
    if(rep<1 || interval<1)return 2;
    int count=argc-3,pids[6];Sample a[6],b[6];
    for(int i=0;i<count;i++){
        pids[i]=atoi(argv[i+3]);char buf[PROC_PIDPATHINFO_MAXSIZE]={0};
        if(!proc_pidpath(pids[i],buf,sizeof(buf)) || !strstr(buf,"GHubRepair")) return 3;
        if(readProc(pids[i],&a[i]))return 4;
    }
    printf("epoch,interval,pid,wallSec,cpuMs,cpuPct,energy_mJ,interruptWakeups,pkgIdleWakeups,footprintMiB,rssMiB,instructions,logicalWrites,peakFootprintMiB\n");
    uint64_t then=mach_absolute_time();
    for(int j=0;j<rep;j++){
        sleep(interval);
        uint64_t t=mach_absolute_time();
        double elapsed=(t-then)*scale*1e-9;
        for(int i=0;i<count;i++){
            if(readProc(pids[i],&b[i])||a[i].ri_proc_start_abstime!=b[i].ri_proc_start_abstime)return 5;
            #define DELTA(k) (b[i].ri_##k-a[i].ri_##k)
            double cpuMs=(DELTA(user_time)+DELTA(system_time))*scale/1e6;
            printf("%lld,%d,%d,%.6f,%.4f,%.6f,%.6f,%llu,%llu,%.3f,%.3f,%llu,%llu,%.3f\n",(long long)time(NULL),j+1,pids[i],elapsed,cpuMs,cpuMs/(elapsed*10),DELTA(energy_nj)/1e6,DELTA(interrupt_wkups),DELTA(pkg_idle_wkups),b[i].ri_phys_footprint/mb,b[i].ri_resident_size/mb,DELTA(instructions),DELTA(logical_writes),b[i].ri_lifetime_max_phys_footprint/mb);
            a[i]=b[i];
        }
        then=t;fflush(stdout);
    }
}
