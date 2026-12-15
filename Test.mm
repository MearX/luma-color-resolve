#import <Metal/Metal.h>
#include "Color.hpp"
#include <cassert>
#include <cstdio>
#include <vector>
#include <filesystem>
#include <fstream>
#include <unistd.h>
struct Pixel{ float r,g,b,a; };
static void selftest(Engine& e){
 Grade g=defaults();g.w=16;g.h=12;g.ip=18;g.op=17;
 Pixel a[216]{},b[204]{};
 for(int i=0;i<216;i++){float c=(i%3==0?95.f:i%3==1?420.f:598.f)/1023;a[i]={c,c,c,.78f};}
 g.view=2;e.run(g,nullptr,a,b);
 assert(b[0].r<.001&&fabs(b[1].r-.462)<.002&&b[2].r>.86&&b[2].r<.90);
 assert(b[171].a==.78f&&fabs(b[1].r-b[1].g)<.0001f);
 g.source=1;e.run(g,nullptr,a,b);assert(fabs(b[2].r-a[2].r)<1e-6);
 g.view=0;g.amount=0;g.look=5;e.run(g,nullptr,a,b);assert(!memcmp(a,b,16*sizeof(Pixel)));
 bool stale=false;try{e.measure(100,g.source);}catch(...){stale=true;}assert(stale);
 std::string path=std::filesystem::absolute("build/test-"+std::to_string(getpid())+".json");
 g.ev=2;g.look=9;g.skinLink=47;saveLook(path,g);Grade c=loadLook(path);
 assert(c.ev==0&&c.skinLink==47&&c.look==9);
 bool blocked=false;try{saveLook(path,g);}catch(...){blocked=true;}assert(blocked);
 std::ofstream(path)<<"{}";blocked=false;try{loadLook(path);}catch(...){blocked=true;}assert(blocked);
 std::ofstream(path)<<R"({"schema":"LumaColor/1","look":3,"amount":92,"skin":27,"complexion":6,"contrast":8,"density":10,"soft":20,"black":6})";
 bool old=false;auto legacy=loadLook(path,&old);assert(old&&legacy.look==3&&legacy.skin==27&&legacy.skinLink==75);
 std::filesystem::remove(path);
 g=defaults();g.source=1;g.w=g.ip=g.op=1024;g.h=2;
 std::vector<Pixel> src(2048),dst(2048);
 for(int i=0;i<1024;i++){
  float z=i/1023.f;
  src[i]={z,z,z,.8f};src[i+1024]={.14f+.64f*z,.14f+.48f*z,.13f+.37f*z,.55f};
 }
 for(int n=0;n<std::size(looks);n++){
  g.look=n;e.run(g,nullptr,src.data(),dst.data());
  for(int i=0;i<2048;i++){
   Pixel p=dst[i]; assert(p.a==src[i].a&&std::isfinite(p.r+p.g+p.b));
   if(i%1024){Pixel q=dst[i-1];assert(std::max({fabs(p.r-q.r),fabs(p.g-q.g),fabs(p.b-q.b)})<.007);
    if(i<1024)assert((p.r-q.r)*.2126+(p.g-q.g)*.7152+(p.b-q.b)*.0722>=-.000001);}
  }
  auto rev=src;std::reverse(rev.begin(),rev.end());auto other=dst;
  e.run(g,nullptr,rev.data(),other.data(),18);std::reverse(other.begin(),other.end());
  assert(!memcmp(other.data(),dst.data(),sizeof(Pixel)*2048));
 }
 puts("PASS: Sony, SDR, alpha, zero mix, stale frame, JSON + v1 migration, monotonic ramps, position/frame invariance x10");
}
int main(int argc,char** argv){
 @autoreleasepool{
  Engine e(argc>4?argv[4]:"build/LumaColor110.ofx.bundle/Contents/Resources");
  if(argc==1){selftest(e);return 0;}
  Grade g=defaults();g.source=atoi(argv[3]);g.w=g.ip=g.op=atoi(argv[2]);g.h=g.w*9/16;
  size_t count=g.w*g.h,bytes=count*16;
  std::vector<uint16_t> buf(count*4);
  auto dev=MTLCreateSystemDefaultDevice();auto queue=[dev newCommandQueue];
  auto a=[dev newBufferWithLength:bytes options:MTLResourceStorageModeShared];
  auto b=[dev newBufferWithLength:bytes options:MTLResourceStorageModeShared];
  auto input=(Pixel*)a.contents,output=(Pixel*)b.contents;
  bool moving=std::string(argv[1])=="move";int frame=0;
  while(fread(buf.data(),8,count,stdin)==count){
   for(size_t i=0;i<count;i++)input[i]={buf[4*i]/65535.f,buf[4*i+1]/65535.f,buf[4*i+2]/65535.f,1};
   for(int i=moving?5:0;i<(moving?6:std::size(looks));i++){
    g.look=i;e.run(g,(__bridge void*)queue,(__bridge void*)a,(__bridge void*)b,frame);
    if(i==0){
     auto m=e.measure(frame,g.source);
     fprintf(stderr,"%s face %d WB %d EV %.2f temp %.0f tint %.0f\n",argv[1],m.face,m.neutral,m.ev,m.temp,m.tint);
    }
    for(size_t j=0;j<count;++j){
     Pixel x=output[j];assert(x.a==1&&std::isfinite(x.r+x.g+x.b)&&x.r>=0&&x.r<=1);
     buf[4*j]=roundf(x.r*65535);buf[4*j+1]=roundf(x.g*65535);buf[4*j+2]=roundf(x.b*65535);buf[4*j+3]=65535;
    }
    if(fwrite(buf.data(),8,count,stdout)!=count)return 3;
   }
   frame++;
  }
  fprintf(stderr,"%s rendered %d source frames\n",argv[1],frame);
  return frame==(moving?48:1)?0:2;
 }
}
