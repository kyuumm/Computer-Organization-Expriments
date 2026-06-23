#include"../include/common.h"
#include<sys/time.h>
#include<assert.h>

uint8_t pmem[MEM_SIZE];
#define SERIAL_PORT 0x10000000
#define RTC_ADDR    0xa0000048
#define FB_ADDR     0xa0000000   // 显存基址（假设）
#define FB_SIZE     (80 * 30 * 4) // 根据实际调整，不影响运行

static uint64_t boot_time = 0;
static uint64_t rtc_counter = 0;   // 模拟的RTC计数器（加速超时）

static uint64_t get_time_internal() {
    struct timeval now;
    gettimeofday(&now, NULL);
    return now.tv_sec * 1000000 + now.tv_usec;
}

static uint64_t get_time() {
    if (boot_time == 0) boot_time = get_time_internal();
    return get_time_internal() - boot_time;
}

inline bool check_addr(uint32_t addr,uint32_t &offset){
    if(addr<MEM_BASE || addr>=MEM_BASE+MEM_SIZE) return false;
    offset = addr-MEM_BASE;
    return true;
}

extern "C" int pmem_read(int raddr){
    // 处理 RTC：使用模拟计数器，每次读增加 10000 微秒，加速超时
    if(raddr == RTC_ADDR) {
        rtc_counter += 10000;
        return (uint32_t)rtc_counter;
    }
    if(raddr == RTC_ADDR + 4) {
        return (uint32_t)(rtc_counter >> 32);
    }

    uint32_t offset;
    if(!check_addr(raddr,offset)) {
        // 非内存地址（如显存读）返回0
        return 0;
    }
    #ifdef CONFIG_MTRACE
        pread_display(raddr, 4);
    #endif
    return *(uint32_t*)(pmem + (offset & ~0x3u));
}

extern "C" void pmem_write(int waddr, int wdata, char wmask){
    // 串口输出
    if(waddr == SERIAL_PORT){
        putchar((char)wdata);
        return;
    }

    // 显存写入：忽略（避免干扰），画面显示通过串口或其他机制
    if (waddr >= FB_ADDR && waddr < FB_ADDR + FB_SIZE) {
        return;
    }

    uint32_t offset;
    if(!check_addr(waddr, offset)) {
        // 其他 MMIO 地址，忽略
        return;
    }

    #ifdef CONFIG_MTRACE
        int len = 4;
        if (wmask == 0x1 || wmask == 0x2 || wmask == 0x4 || wmask == 0x8) len = 1;
        else if (wmask == 0x3 || wmask == 0xC) len = 2;
        pwrite_display(waddr, len);
    #endif

    uint32_t offset_aligned = offset & ~0x3u;
    for(int i=0; i<4; i++){
        if(wmask & (1<<i)){
            pmem[offset_aligned + i] = (wdata >> (i * 8)) & 0xFF;
        }
    }
}

long load_image(const char *img_file){
    if(img_file == NULL) return 0;
    FILE *fp = fopen(img_file,"rb");
    if(fp==NULL){
        printf("Can not open '%s'\n", img_file);
        return 0;
    }

    fseek(fp,0,SEEK_END);
    long size = ftell(fp);
    fseek(fp,0,SEEK_SET);

    if(size > MEM_SIZE) size = MEM_SIZE;

    int ret = fread(pmem,size,1,fp);
    assert(ret==1);
    fclose(fp);
    return size;
}