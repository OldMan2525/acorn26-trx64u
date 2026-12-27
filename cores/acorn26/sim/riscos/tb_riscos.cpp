// SPDX-License-Identifier: GPL-3.0-or-later
// The machine, keyboard controller, CMOS RAM and memory controller with one clock, for tb_riscos.cpp: real RISC OS in simulation (D35).
#include "Vrostop.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <vector>
#include <string>
#include <time.h>
#include <unistd.h>
#include <sys/stat.h>
static Vrostop*t; static uint8_t mem[0x600000]; static uint64_t cyc; struct Q{uint32_t a;uint64_t due;}; static std::deque<Q> q;
static FILE*im[2]; static FILE*hd; static uint8_t buf[512]; static int st,cnt,wrd,ishd,un; static long pos; static FILE*lg;
static int slow; static uint32_t rs=12345; static uint32_t rnd(){rs^=rs<<13;rs^=rs>>17;rs^=rs<<5;return rs;}
// the checker: a cached read of logical RAM must give what the CPU wrote there last (the shadow is dropped at a cache flush and when MEMC is written)
static uint32_t shv[1<<23]; static uint32_t shg[1<<23]; static uint32_t gen=1; static int bad;
static uint8_t vmem[0x1000000];      // DDR2 0x01800000 on: what the frame writer wrote
// the picture the layer would show, as a PPM: the canvas's buffer 0, or mode 23's own picture
static void shot(const char*n){ bool big=t->geo>>31; int w=big?1152:640,h=big?896:512; const uint8_t*p=vmem+(big?0xE00000:0); FILE*f=fopen(n,"wb"); fprintf(f,"P6 %d %d 255\n",w,h);
 for(int i=0;i<w*h;i++){int c=p[2*i]|p[2*i+1]<<8;fputc((c>>11)*255/31,f);fputc((c>>5&63)*255/63,f);fputc((c&31)*255/31,f);} fclose(f); fprintf(stderr,"geo %08X, frames %u\n",t->geo,t->vframes); }
static void check(){ if(t->ck_flush)gen++; if(!t->ck_v)return; uint32_t a=t->ck_a&0x3ffffff; if(a>=0x3600000&&t->ck_we){gen++;return;} if(a>=0x2000000)return; uint32_t i=a>>2;
 if(t->ck_we){uint32_t m=0;for(int b=0;b<4;b++)if(t->ck_be>>b&1)m|=255u<<8*b; if(m==0xffffffffu||shg[i]==gen){shv[i]=(shg[i]==gen?shv[i]&~m:0)|(t->ck_w&m);shg[i]=gen;}}
 else if(shg[i]!=gen){shv[i]=t->ck_r;shg[i]=gen;} else if(shv[i]!=t->ck_r){ if(bad++<400){fprintf(lg,"%.4f ms STALE %07X read %08X, last written %08X, cached %d\n",cyc/42000.,a,t->ck_r,shv[i],t->ck_c);fflush(lg);} shv[i]=t->ck_r; } }
static void one(){ t->c_rd_valid=0; if(!q.empty()&&q.front().due<=cyc){memcpy(&t->c_rd_data[0],mem+q.front().a,16);t->c_rd_valid=1;q.pop_front();}
 t->c_rdy=!slow||(rnd()&3); if(t->c_en&&t->c_rdy){ uint32_t a=(t->c_addr*2u-0x2000000u); if(a>=0x600000)a=0x5ffff0; a&=~15u; if(t->c_cmd==1){uint64_t d=cyc+(slow?12+rnd()%slow:8); if(!q.empty()&&d<=q.back().due)d=q.back().due+1; q.push_back({a,d});} else for(int j=0;j<16;j++) if(!(t->c_wdf_mask>>j&1)) if(a+j<0x400000) mem[a+j]=((uint8_t*)&t->c_wdf_data[0])[j]; }
 t->sd_buff_wr=0; t->img_mounted=0;
 switch(st){case 0: if(t->sd_rd||t->sd_wr||t->hd_rd||t->hd_wr){ishd=!(t->sd_rd||t->sd_wr);wrd=ishd?t->hd_wr:t->sd_wr!=0;un=((t->sd_rd|t->sd_wr)>>1)&1;pos=(ishd?t->hd_lba:t->sd_lba)*512L;FILE*f=ishd?hd:im[un];if(!wrd&&f){memset(buf,0,512);fseek(f,pos,0);(void)!fread(buf,1,512,f);}st=1;cnt=4000; fprintf(lg,"%.2f ms %s %s %ld\n",cyc/42000.,ishd?"hd":"fd",wrd?"WR":"RD",pos/512);fflush(lg);}break;
 case 1: if(!--cnt){(ishd?t->hd_ack:t->sd_ack)=1;st=2;cnt=20;}break; case 2: if(!--cnt){st=3;cnt=0;t->sd_buff_addr=0;}break;
 case 3:{int k=cnt>>2,ph=cnt&3;t->sd_buff_addr=k; if(!wrd){t->sd_buff_dout=buf[2*k]|buf[2*k+1]<<8;t->sd_buff_wr=ph==2;}else if(ph==3){int v=ishd?t->hd_din:t->sd_buff_din;buf[2*k]=v;buf[2*k+1]=v>>8;} if(++cnt==1024){st=4;cnt=8;}}break;
 case 4: if(!--cnt){t->sd_ack=0;t->hd_ack=0;st=5;cnt=64;FILE*f=ishd?hd:im[un];if(wrd&&f){fseek(f,pos,0);fwrite(buf,1,512,f);fflush(f);}}break; case 5: if(!--cnt)st=0;break;}
 if(t->fw_en){ uint32_t a=t->fw_a*2u-0x01800000u; if(a<sizeof vmem-15)memcpy(vmem+a,&t->fw_d[0],16); }
 check(); t->clk=1; t->eval(); t->clk=0; t->eval(); cyc++;
 if(t->fdt_we){uint32_t e=t->fdt_d; if((e>>28)==1||(e>>28)==3)if(!((e>>28)==1&&((e>>12)&3)==3))fprintf(lg,"%.2f ms %s %02X\n",cyc/42000.,(e>>28)==3?"latchA":((e>>12)&3)==0?"CMD":((e>>12)&3)==1?"trk":"sec",e>>20&255),fflush(lg);} }
static void ms(double n){uint64_t e=cyc+(uint64_t)(n*42000);while(cyc<e)one();}
static int km(char c,bool&sh){ sh=false; static const char*l="\x7f\r\x01\x02\x03\x04\x05\x06" "3wa4zse\x07" "5rd6cftx" "7yg8bhuv" "9ij0mkon" "+pl-.:@," "#*;\x08\x09=^/" "1\x0a\x0b" "2 \x0cq\x0d"; const char*p=strchr(l,c); if(p)return p-l; if(c=='$'){sh=true;return 11;} return -1; }
static void press(std::vector<int> k){ for(int x:k){t->keys|=1ull<<x;ms(25);} ms(35); t->keys=0; ms(40);}
static void typ(const char*s){ for(;*s;s++){bool sh;int k=km(*s=='~'?'\r':*s,sh); if(k<0){fprintf(stderr,"no key %c\n",*s);continue;} if(sh)press({15,k});else press({k});} }
static void dump(const char*n){FILE*f=fopen(n,"wb");fwrite(mem,1,0x400000,f);fclose(f);}
int main(int c,char**v){ Verilated::commandArgs(c,v); t=new Vrostop; lg=fopen("log.txt","w"); srand(1); if(getenv("SLOW"))slow=atoi(getenv("SLOW")); for(auto&x:mem)x=rand(); if(FILE*m=fopen("ram.bin","rb")){(void)!fread(mem,1,0x400000,m);fclose(m);fprintf(stderr,"RAM from ram.bin\n");} FILE*f=fopen(v[1],"rb"); (void)!fread(mem+0x400000,1,0x200000,f); fclose(f);
 im[0]=fopen("fd0.adf","r+b"); im[1]=fopen("fd1.adf","r+b"); hd=fopen("hd0.hdf","r+b"); t->rst=1; for(int i=0;i<200;i++)one();
 if(FILE*p=fopen("ide.rom","rb")){int b,a=0;while((b=fgetc(p))!=EOF){t->prom_we=1;t->prom_a=a++;t->prom_d=b;one();t->prom_we=0;one();}fclose(p); fprintf(stderr,"ide rom %d\n",a);}
 if(hd){fseek(hd,0,2);t->hd_size=ftell(hd)/512;t->hd_present=1;t->hd_tgl=1;} for(int i=0;i<200;i++)one(); t->rst=0;
 // script on argv: "ms:N" "key:F12" "type:..." "dump:name" "mount"
 FILE*cf=fopen("cmd.fifo","r+"); char ln[400]; while(fgets(ln,400,cf)){ std::string a=ln; while(!a.empty()&&(a.back()=='\n'))a.pop_back(); if(a=="quit")break; time_t w=time(0); if(a.rfind("ms:",0)==0){ double n=atof(a.c_str()+3); for(double k=0;k<n;k+=500){ms(500);} } else if(a=="reset"){t->rst=1;for(int k=0;k<420000;k++)one();t->rst=0;} else if(a=="F12")press({61,3}); else if(a.rfind("type:",0)==0)typ(a.c_str()+5); else if(a.rfind("keys:",0)==0){std::vector<int>k;for(char*p=strtok(ln+5,",");p;p=strtok(0,","))k.push_back(atoi(p));press(k);} else if(a.rfind("mouse:",0)==0){int x,y,n;sscanf(ln+6,"%d,%d,%d",&x,&y,&n);for(int j=0;j<n;j++){t->m_dx=x;t->m_dy=y;t->m_tgl=!t->m_tgl;ms(20);}} else if(a.rfind("fork:",0)==0){ // the child goes on in directory a[5..] with its own fifo, log and images
    fflush(0); if(fork()==0){ if(chdir(a.c_str()+5)){perror("cd");_exit(1);} fclose(cf); cf=fopen("cmd.fifo","r+"); lg=fopen("log.txt","w"); (void)!freopen("e.txt","w",stderr); setvbuf(stderr,0,_IONBF,0); for(int d=0;d<2;d++){if(im[d])fclose(im[d]); im[d]=fopen(d?"fd1.adf":"fd0.adf","r+b");} if(hd){fclose(hd);hd=fopen("hd0.hdf","r+b");} } }
  else if(a=="eject"||a=="mount0"){ if(a=="mount0"){ if(im[0])fclose(im[0]); im[0]=fopen("fd0.adf","r+b"); } t->img_size=a=="eject"?0:819200; for(int k=0;k<8;k++)one(); t->img_mounted=1; t->clk=1;t->eval();t->clk=0;t->eval();cyc++; for(int k=0;k<4000;k++)one(); }
  else if(a.rfind("btn:",0)==0){t->m_btn=atoi(ln+4);ms(60);} else if(a.rfind("dump:",0)==0)dump(a.c_str()+5); else if(a.rfind("shot:",0)==0)shot(a.c_str()+5);
  else if(a=="mount"){for(int d=0;d<2;d++)if(im[d]){t->img_size=819200;for(int k=0;k<8;k++){t->img_mounted=0;one();} t->img_mounted=1<<d; t->eval(); /*held one clock*/ {t->clk=1;t->eval();t->clk=0;t->eval();cyc++;} for(int k=0;k<4000;k++)one();}}
  fprintf(stderr,"%s: at %.0f ms, %ld s\n",a.c_str(),cyc/42000.,(long)(time(0)-w)); } }
