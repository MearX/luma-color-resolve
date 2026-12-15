#pragma once
#include "Shared.h"
#include <string>
#include <memory>
#include <algorithm>
#include <cmath>
#include <stdexcept>
#include <iterator>
inline constexpr const char* looks[]={"基础还原","科技暗调","自然暖调","明亮白棚","晴窗日光","深海青蓝","琥珀夜灯","柔雾奶油","银灰金属","森系胶片"};
struct Dial {const char *key,*title; float Grade::*v; int group; double lo,hi,initial;};
inline constexpr Dial controls[]={
 {"amount","风格强度",&Grade::amount,0,0,100,100},
 {"ev","曝光（档）",&Grade::ev,1,-3,3,0},
 {"temp","冷暖",&Grade::temp,1,-100,100,0},
 {"tint","绿 / 品红",&Grade::tint,1,-100,100,0},
 {"skinLink","肤色随景",&Grade::skinLink,2,0,100,75},
 {"neutralLink","中性色随景",&Grade::neutralLink,2,0,100,80},
 {"skin","肤色统一",&Grade::skin,2,0,100,28},
 {"complexion","肤色冷暖",&Grade::complexion,2,-100,100,0},
 {"contrast","中调对比",&Grade::contrast,3,-100,100,0},
 {"density","色彩密度",&Grade::density,3,-100,100,0},
 {"soft","高光柔化",&Grade::soft,3,0,100,0},
 {"black","暗部深度",&Grade::black,3,-100,100,0}
};
inline Grade defaults(){
 Grade p{};for(auto c:controls)p.*c.v=c.initial;p.look=2;return p;
}
struct Meter {bool face=false,neutral=false;float ev=0,temp=0,tint=0;};
struct Engine{
 struct Impl;std::unique_ptr<Impl> p;
 Engine(const std::string&);~Engine();
 void run(Grade g,void* queue,void* input,void* output,double time=0);
 Meter measure(double time,int source);
};
void saveLook(const std::string&,Grade);
Grade loadLook(const std::string&,bool* legacy=nullptr);
