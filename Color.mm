#import <Foundation/Foundation.h>
#import <Vision/Vision.h>
#import <Metal/Metal.h>
#include "Color.hpp"
#include <vector>
#include <mutex>
using Buf=id<MTLBuffer>;
using Queue=id<MTLCommandQueue>;
using Pipe=id<MTLComputePipelineState>;
static void require(bool ok,const char* msg){if(!ok)throw std::runtime_error(msg);}
static float median(std::vector<float>& v){
 auto mid=v.begin()+v.size()/2;std::nth_element(v.begin(),mid,v.end());return *mid;
}
struct Engine::Impl{
 std::string folder;
 id<MTLDevice> dev=nil;
 Queue own=nil;
 Pipe prep=nil,finish=nil;
 std::mutex lock;
 Buf recent=nil; int sw=0,sh=0,source=-1;
 double timestamp=-1e18;
 explicit Impl(std::string s):folder(s){}
 void init(id<MTLDevice> d){
  require(d!=nil,"Metal unavailable");
  if(dev==d && finish && prep)return;
  NSError *e=nil;NSString *path=@(folder.c_str());
  NSMutableString *code=[NSMutableString string];
  for(NSString *name in @[@"Shared.h",@"Grade.metal"]){
   NSString *piece=[NSString stringWithContentsOfFile:[path stringByAppendingPathComponent:name] encoding:NSUTF8StringEncoding error:&e];
   if(!piece)throw std::runtime_error(e.localizedDescription.UTF8String);
   [code appendString:piece];
  }
  id<MTLLibrary> lib=[d newLibraryWithSource:code options:nil error:&e];
  if(!lib)throw std::runtime_error(e.localizedDescription.UTF8String);
  prep=[d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"preview"] error:&e];
  finish=[d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"grade"] error:&e];
  if(!prep||!finish)throw std::runtime_error(e.localizedDescription.UTF8String);
  own=[d newCommandQueue];dev=d;
 }
 void dispatch(id<MTLCommandBuffer> cmd,Pipe stage,Buf src,Buf dst,Grade& g,int w,int h){
  auto enc=[cmd computeCommandEncoder];
  require(enc!=nil,"Metal encoder unavailable");
  [enc setComputePipelineState:stage];
  [enc setBuffer:src offset:0 atIndex:0];[enc setBuffer:dst offset:0 atIndex:1];
  [enc setBytes:&g length:sizeof(g) atIndex:2];

  [enc dispatchThreads:MTLSizeMake(w,h,1) threadsPerThreadgroup:MTLSizeMake(16,8,1)];
  [enc endEncoding];
 }
 Meter evaluate(Buf thumb,int w,int h){
  Meter m;float cx=0,cy=0,rx=0,ry=0;
  auto bytes=(const unsigned char*)thumb.contents;
  NSData *data=[NSData dataWithBytesNoCopy:(void*)bytes length:w*h*4 freeWhenDone:NO];
  CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
  CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
  CGImageRef im=CGImageCreate(w,h,8,32,w*4,space,kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst,provider,nullptr,false,kCGRenderingIntentDefault);
  CGColorSpaceRelease(space);CGDataProviderRelease(provider);
  if(!im)return m;
  VNImageRequestHandler *handler=[[VNImageRequestHandler alloc] initWithCGImage:im options:@{}];CGImageRelease(im);
  VNDetectFaceRectanglesRequest *faces=[VNDetectFaceRectanglesRequest new];
  NSError *err=nil;
  if(![handler performRequests:@[faces] error:&err])return m;
  for(VNFaceObservation *obs in faces.results){
   CGRect r=obs.boundingBox;if(r.size.width<=rx*2||obs.confidence<.55)continue;
   cx=CGRectGetMidX(r);cy=1-CGRectGetMidY(r);rx=r.size.width*.5;ry=r.size.height*.6;
  }
  if(rx<=0)return m;
  std::vector<float> cheek,rd,bd;
  for(int j=0;j<h;j++)for(int i=0;i<w;i++){
   const auto *pixel=bytes+(j*w+i)*4;
   float r=pixel[2]/255.f,v=pixel[1]/255.f,b=pixel[0]/255.f,y=.2126*r+.7152*v+.0722*b;
   float x=fabs(((i+.5f)/w-cx)/rx),z=((j+.5f)/h-cy)/ry;
   if(x<.76&&x>.24&&z>-.07&&z<.39&&y>.12&&y<.98&&r>b&&v>b-.03)cheek.push_back(y);
   if(x>1.4&&y>.33&&y<.93&&std::max({r,v,b})-std::min({r,v,b})<.055){
    rd.push_back(log2(r/v));bd.push_back(log2(b/v));
   }
  }
  if(cheek.size()>=10){
   m.face=true;m.ev=std::clamp(2.25f*log2f(.66f/median(cheek)),-.8f,.8f);
  }
  if(rd.size()>size_t(w*h/200)){
   float r=median(rd),b=median(bd);m.neutral=true;
   m.temp=std::clamp(roundf((b-r)*72.f),-15.f,15.f);
   m.tint=std::clamp(roundf(-(r+b)*68.f),-12.f,12.f);
  }
  return m;
 }
};
Engine::Engine(const std::string& folder):p(new Impl(folder)){}
Engine::~Engine()=default;
Meter Engine::measure(double time,int source){
 @autoreleasepool{
  Buf thumb;int w,h;
  {
   std::lock_guard<std::mutex> guard(p->lock);
   require(p->recent && p->source==source && fabs(p->timestamp-time)<.51,"请暂停在正脸帧，待画面刷新后重试");
   thumb=p->recent;w=p->sw;h=p->sh;
  }
  return p->evaluate(thumb,w,h);
 }
}
void Engine::run(Grade g,void* queue,void* input,void* output,double time){
 @autoreleasepool{
  std::lock_guard<std::mutex> guard(p->lock);
  Queue q=(__bridge Queue)queue;id<MTLDevice> dev=q?q.device:MTLCreateSystemDefaultDevice();
  p->init(dev);
  int w=g.w,h=g.h,outRow=g.op;
  require(w>0&&h>0&&input&&output,"Invalid frame");
  size_t row=size_t(w)*16;
  Buf a=nil,b=nil;
  if(q){
   a=(__bridge Buf)input;b=(__bridge Buf)output;
   require(a.length>=row*h&&b.length>=row*h&&a!=b,"Invalid GPU buffer");
   if(g.ip<w||size_t(g.ip)*h*16>a.length)g.ip=w;
   if(g.op<w||size_t(g.op)*h*16>b.length)g.op=w;
  }else{
   require(abs(g.ip)>=w&&abs(g.op)>=w,"Invalid CPU stride");
   q=p->own;a=[dev newBufferWithLength:row*h options:MTLResourceStorageModeShared];
   b=[dev newBufferWithLength:row*h options:MTLResourceStorageModeShared];
   require(a&&b,"Not enough GPU memory");
   for(int j=0;j<h;j++)memcpy((char*)a.contents+j*row,(char*)input+ptrdiff_t(j)*g.ip*16,row);
   g.ip=g.op=w;
  }
  float scale=std::min(1.f,512.f/std::max(w,h));
  g.sw=std::max(1,int(round(w*scale)));g.sh=std::max(1,int(round(h*scale)));
  Buf thumb=[dev newBufferWithLength:g.sw*g.sh*4 options:MTLResourceStorageModeShared];
  require(thumb!=nil,"Missing preview storage");
  // One command buffer. Face detection is only invoked by the explicit balance button.
  auto cmd=[q commandBuffer];require(cmd!=nil,"Metal command queue unavailable");
  p->dispatch(cmd,p->prep,a,thumb,g,g.sw,g.sh);
  p->dispatch(cmd,p->finish,a,b,g,w,h);
  [cmd commit];[cmd waitUntilCompleted];
  if(cmd.status==MTLCommandBufferStatusError)throw std::runtime_error(cmd.error.localizedDescription.UTF8String);
  p->recent=thumb;p->sw=g.sw;p->sh=g.sh;p->timestamp=time;p->source=g.source;
  if(!queue)for(int j=0;j<h;j++)memcpy((char*)output+ptrdiff_t(j)*outRow*16,(char*)b.contents+j*row,row);
 }
}
// Only the creative controls travel with a look. Keep input, balance, and viewer local.
static NSString* pathFor(std::string s){
 NSString* path=[@(s.c_str()) stringByExpandingTildeInPath];
 require(path.isAbsolutePath&&[path.pathExtension.lowercaseString isEqual:@"json"],"请选择 .json 文件");
 return path;
}
void saveLook(const std::string& s,Grade g){
 @autoreleasepool{
  NSString* path=pathFor(s);
  NSMutableDictionary *doc=[@{@"schema":@"LumaColor/1.1",@"look":@(g.look)} mutableCopy];
  for(auto c:controls)if(c.group!=1)doc[@(c.key)]=@(g.*c.v);
  NSData *d=[NSJSONSerialization dataWithJSONObject:doc options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:nil];
  require(d&&[d writeToFile:path options:NSDataWritingWithoutOverwriting error:nil],"未导出，请换用未占用的文件名并检查权限");
 }
}
Grade loadLook(const std::string& s,bool* legacy){
 @autoreleasepool{
  NSString* path=pathFor(s);
  NSDictionary *attr=[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
  require([attr.fileType isEqual:NSFileTypeRegular]&&attr.fileSize<32768,"文件不存在或过大");
  NSData *d=[NSData dataWithContentsOfFile:path];
  id doc=d?[NSJSONSerialization JSONObjectWithData:d options:0 error:nil]:nil;
  require([doc isKindOfClass:NSDictionary.class],"不是映色预设");
  bool old=[doc[@"schema"] isEqual:@"LumaColor/1"];
  require(old||[doc[@"schema"] isEqual:@"LumaColor/1.1"],"不是映色预设");
  if(legacy)*legacy=old;
  auto val=[&](NSString *key,float lo,float hi){
   id obj=doc[key];
   require([obj isKindOfClass:NSNumber.class]&&CFGetTypeID((__bridge CFTypeRef)obj)!=CFBooleanGetTypeID(),"预设参数缺失");
   float v=[obj floatValue];require(std::isfinite(v)&&v>=lo&&v<=hi,"预设超出范围");return v;
  };
  Grade g=defaults();float look=val(@"look",0,old?3:std::size(looks)-1);require(floorf(look)==look,"风格编号错误");g.look=look;
  for(auto c:controls)if(c.group!=1){
   if(old && (c.v==&Grade::skinLink||c.v==&Grade::neutralLink))continue;
   g.*c.v=val(@(c.key),c.lo,c.hi);
  }
  return g;
 }
}
