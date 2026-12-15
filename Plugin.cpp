#include <ofxsImageEffect.h>
#include "Color.hpp"
#include <filesystem>
#include <dlfcn.h>

#include <cstdio>
using namespace OFX;
namespace {
constexpr char title[]="映色 Luma Color 1.1";
std::string resources(){
 Dl_info info{};
 if(!dladdr((void*)&resources,&info))throw std::runtime_error("No bundle location");
 return (std::filesystem::path(info.dli_fname).parent_path().parent_path()/"Resources").string();
}
class ColorFX final: public ImageEffect {
 Clip *in,*out;
 DoubleParam* dial[std::size(controls)];
 ChoiceParam *source,*look,*view;
 StringParam *message,*importFile,*exportFile,*fileStatus;

 Engine engine;
 Grade read(double t){
  Grade g{};
  for(size_t i=0;i<std::size(controls);i++)g.*controls[i].v=dial[i]->getValueAtTime(t);
  source->getValueAtTime(t,g.source);look->getValueAtTime(t,g.look);
  view->getValueAtTime(t,g.view);return g;
 }
 void set(const Grade& g,bool balance){
  beginEditBlock(balance?"映色 · 口播校正":"映色 · 应用风格");
  try{
   if(!balance)look->setValue(g.look);
   for(size_t i=0;i<std::size(controls);++i)if((controls[i].group==1)==balance)
    dial[i]->setValue(g.*controls[i].v);
  }catch(...){endEditBlock();throw;}
  endEditBlock();
 }
public:
 explicit ColorFX(OfxImageEffectHandle h):ImageEffect(h),engine(resources()){
  in=fetchClip(kOfxImageEffectSimpleSourceClipName);out=fetchClip(kOfxImageEffectOutputClipName);
  for(size_t i=0;i<std::size(controls);i++)dial[i]=fetchDoubleParam(controls[i].key);
  source=fetchChoiceParam("inputMode");look=fetchChoiceParam("style");view=fetchChoiceParam("viewer");
  message=fetchStringParam("feedback");importFile=fetchStringParam("fromFile");exportFile=fetchStringParam("toFile");fileStatus=fetchStringParam("teamStatus");
 }
 void changedParam(const InstanceChangedArgs& a,const std::string& key)override{
  if(a.reason!=eChangeUserEdit)return;
  if(key=="resetLook"){set(defaults(),false);return;}
  if(key=="resetBalance"){set(defaults(),true);message->setValue("校正已归零");return;}
  if(key=="balance"){
   Grade g=read(a.time);Meter m;
   try{m=engine.measure(a.time,g.source);}
   catch(const std::exception& e){message->setValue(e.what());return;}
   if(!m.face){message->setValue("未找到足够的脸颊样本，请换正脸帧");return;}
   g.ev=roundf(m.ev*100)*.01f;
   if(m.neutral){g.temp=m.temp;g.tint=m.tint;}
   set(g,true);message->setValue(m.neutral?"已锁定曝光和估算白平衡":"已锁定曝光，中性色不足，保留原白平衡");return;
  }
  if(key=="import"||key=="export"){
   try{
    std::string path;
    if(key=="import"){importFile->getValue(path);bool old=false;set(loadLook(path,&old),false);fileStatus->setValue(old?"已迁移 1.0 通用参数，跳过分区设置":"已导入，保留本镜头校正");}
    else{exportFile->getValue(path);saveLook(path,read(a.time));fileStatus->setValue("已导出风格，不含本镜头校正");}
   }catch(const std::exception& e){fileStatus->setValue(e.what());}
  }
 }
 void render(const RenderArguments& a)override{
  std::unique_ptr<OFX::Image> A(in->fetchImage(a.time)),B(out->fetchImage(a.time));
  if(!A||!B)throwSuiteStatusException(kOfxStatFailed);
  auto x=A->getBounds(),y=B->getBounds();
  if(x.x1!=y.x1||x.x2!=y.x2||x.y1!=y.y1||x.y2!=y.y2||
   A->getPixelDepth()!=eBitDepthFloat||B->getPixelDepth()!=eBitDepthFloat||
   A->getPixelComponents()!=ePixelComponentRGBA||B->getPixelComponents()!=ePixelComponentRGBA||
   (a.isEnabledMetalRender&&!a.pMetalCmdQ))throwSuiteStatusException(kOfxStatErrUnsupported);
  Grade g=read(a.time);g.w=x.x2-x.x1;g.h=x.y2-x.y1;g.ip=A->getRowBytes()/16;g.op=B->getRowBytes()/16;
  try{
   engine.run(g,a.isEnabledMetalRender?a.pMetalCmdQ:nullptr,A->getPixelData(),B->getPixelData(),a.time);
  }catch(const std::exception& e){fprintf(stderr,"[Luma Color] %s\n",e.what());throwSuiteStatusException(kOfxStatFailed);}
 }
};
class Factory final:public PluginFactoryHelper<Factory>{
public:
 Factory():PluginFactoryHelper<Factory>("studio.lumaportrait.resolve.color110",1,1){}
 void describe(ImageEffectDescriptor& d)override{
  d.setLabels(title,title,title);d.setPluginGrouping("Luma Studio");
  d.setPluginDescription("全画面统一调色 · 无人物抠像 · Sony S-Log3 原片或已还原的 Rec.709。请勿重复还原，输出为 SDR。");
  d.addSupportedContext(eContextFilter);d.addSupportedContext(eContextGeneral);
  d.addSupportedBitDepth(eBitDepthFloat);d.setRenderThreadSafety(eRenderInstanceSafe);
  d.setHostFrameThreading(false);d.setSupportsMultiResolution(false);d.setSupportsTiles(false);
  d.setSupportsMultipleClipPARs(false);d.setSupportsMetalRender(true);d.setRenderTwiceAlways(false);d.setSingleInstance(false);
 }
 void describeInContext(ImageEffectDescriptor& d,ContextEnum)override{
  for(auto key:{kOfxImageEffectSimpleSourceClipName,kOfxImageEffectOutputClipName}){
   auto clip=d.defineClip(key);clip->addSupportedComponent(ePixelComponentRGBA);clip->setSupportsTiles(false);
  }
  using Group=GroupParamDescriptor;
  auto page=d.definePageParam("Controls");
  auto add=[&](auto p,const char* s,Group* parent=nullptr){p->setLabels(s,s,s);if(parent)p->setParent(*parent);page->addChild(*p);};
  auto group=[&](const char* id,const char* name,Group* parent=nullptr){auto p=d.defineGroupParam(id);p->setOpen(false);add(p,name,parent);return p;};
  auto choose=[&](const char* id,const char* name,int value,std::initializer_list<const char*> items,Group* parent=nullptr){
   auto p=d.defineChoiceParam(id);for(auto s:items)p->appendOption(s);p->setDefault(value);add(p,name,parent);return p;
  };
  auto button=[&](const char* id,const char* name,Group* parent,const char* hint){
   auto p=d.definePushButtonParam(id);p->setHint(hint);add(p,name,parent);
  };
  auto string=[&](const char* id,const char* name,Group* parent,const char* value,bool file=false,bool exists=false){
   auto p=d.defineStringParam(id);p->setAnimates(false);p->setIsPersistant(false);p->setEvaluateOnChange(false);p->setCanUndo(false);
   p->setStringType(file?eStringTypeFilePath:eStringTypeLabel);if(file)p->setFilePathExists(exists);
   p->setDefault(value);add(p,name,parent);
  };
  auto sliders=[&](int section,Group* parent){
   for(auto c:controls)if((c.v==&Grade::ev?0:c.group)==section){
    auto p=d.defineDoubleParam(c.key);p->setDoubleType(eDoubleTypePlain);p->setRange(c.lo,c.hi);p->setDisplayRange(c.lo,c.hi);
    bool ev=c.v==&Grade::ev;p->setDigits(ev?2:0);p->setIncrement(ev?.01:1);p->setDefault(c.initial);
    if(c.v==&Grade::amount)p->setHint("仅混合内置风格。基础还原和手动调整独立生效。");
    if(c.v==&Grade::skinLink)p->setHint("增大时红橙色中间调更多跟随环境光和冷暖，不使用人物轮廓。");
    if(c.v==&Grade::neutralLink)p->setHint("增大时灰白衣物、墙面和其他低饱和物体更多跟随环境冷暖。");
    add(p,c.title,parent);
   }
  };
  choose("inputMode","输入",0,{"Sony S-Log3 / S-Gamut3.Cine","已还原 · Rec.709"})->setHint("直接接原片用 Sony，前面已有 709 转换用第二项。");
  auto styles=d.defineChoiceParam("style");
  for(auto name:looks)styles->appendOption(name);
  styles->setDefault(defaults().look);add(styles,"口播风格");
  sliders(0,nullptr);
  button("balance","一键校正并锁定",nullptr,"可选。暂停在正脸帧，估算曝光和白平衡。不会跟随动作改变。");
  string("feedback","取样",nullptr,"可选 · 暂停在正脸帧后校正");
  auto adv=group("advanced","高级");
  choose("viewer","查看",0,{"成片","左还原 / 右调色","只看输入还原"},adv);
  sliders(1,adv);button("resetBalance","校正归零",adv,"清零曝光、冷暖和偏色");
  sliders(2,adv);sliders(3,adv);
  button("resetLook","重置风格",adv,"恢复自然暖调，保留镜头曝光和白平衡");
  auto team=group("team","团队预设 · JSON",adv);
  string("toFile","新建文件",team,"",true,false);
  button("export","导出当前风格",team,"选择未占用的 .json 文件名，保留本镜头专用校正，不写入预设。");
  string("fromFile","已有文件",team,"",true,true);
  button("import","导入并应用",team,"读取风格，不覆盖本镜头曝光与白平衡。");
  string("teamStatus","状态",team,"文件名请以 .json 结尾");
 }
 ImageEffect* createInstance(OfxImageEffectHandle h,ContextEnum)override{return new ColorFX(h);}
};
}
void OFX::Plugin::getPluginIDs(PluginFactoryArray& a){static Factory factory;a.push_back(&factory);}
