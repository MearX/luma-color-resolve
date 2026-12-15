#include <metal_stdlib>
using namespace metal;
float luma(float3 c){return dot(c,float3(.2126f,.7152f,.0722f));}
float3 display(float3 s,constant Grade& g,bool adjusted){
 float ev=adjusted?g.ev:0.f;
 float3 gains=adjusted?exp2(float3(g.temp*.0037f+g.tint*.0013f,-g.tint*.0026f,-g.temp*.0037f+g.tint*.0013f)):float3(1.f);
 if(g.source==1)return s*gains*exp2(ev*.45f);
 // Full range Sony S-Log3 -> linear S-Gamut3.Cine -> linear Rec.709.
 float3 code=clamp(s,-.1f,1.3f)*1023.f;
 float3 z=select((code-95.f)*(.01125f/76.21029469f),.19f*pow(10.f,(code-420.f)/261.5f)-.01f,code>=171.21029469f);
 float3 v=float3(dot(z,float3(1.6269474,-.5401385,-.0868089)),
                 dot(z,float3(-.1785155,1.4179409,-.2394254)),
                 dot(z,float3(-.0444361,-.1959200,1.2403561)));
 v*=exp2(ev)*gains*gains;
 // SDR shoulder with a continuous slope; use luminance to preserve hue.
 float y=max(.00001f,luma(v));
 float Y=y<.33f?pow(y,.45f):1.f-.392800685f*exp(-2.110f*(y-.33f));
 float3 rgb=pow(max(0.f,v/y),float3(.45f))*Y;
 float peak=max(rgb.r,max(rgb.g,rgb.b));
 if(peak>1.f)rgb=mix(float3(Y),rgb,saturate((1.f-Y)/max(.0001f,peak-Y)));
 return saturate(rgb);
}
kernel void preview(device const float4* a[[buffer(0)]],device uchar4* dest[[buffer(1)]],constant Grade& g[[buffer(2)]],uint2 id[[thread_position_in_grid]]){
 int2 p=int2((float2(id)+.5f)*float2(g.w,g.h)/float2(g.sw,g.sh));
 int k=(g.h-1-p.y)*g.ip+p.x;
 float3 c=display(a[k].rgb,g,false);
 dest[id.y*g.sw+id.x]=uchar4(uchar3(255.f*saturate(c.bgr)+.5f),255);
}
// Continuous colour and tonal transforms. No face, body, spatial or temporal matte.
struct Look {
 float low,mid,high,contrast,black,knee;
 float shadowTemp,midTemp,highlightTemp,green,saturation,skinLift,skinSat;
};
constant Look recipes[10]={
 // lift shadows / midtones / highlights, contrast, black, shoulder, tonal temperatures, green, chroma, complexion
 {0,0,0,0,0,0,0,0,0,0,0,0,0},
 {-.058,-.068,-.024,.145,.018,.26, -.083,-.066,-.044,-.004,-.095,.042,-.032},
 {-.024,-.009,.006,.098,.012,.28, -.013,.016,.026,.000,.045,.012,-.040},
 {.062,.082,.047,.032,.003,.53, -.019,-.015,-.008,.001,-.062,-.014,-.078},
 {.004,.040,.039,.103,.015,.28, -.036,-.012,.034,.010,.102,.008,-.043},
 {-.086,-.106,-.059,.180,.017,.40, -.106,-.085,-.056,.022,-.068,.056,.026},
 {-.075,-.049,-.018,.142,.019,.48, -.031,.046,.093,-.006,-.012,.013,-.060},
 {.064,.047,.018,-.085,-.020,.68, .018,.025,.034,-.006,-.132,-.010,-.066},
 {-.041,-.031,.002,.184,.026,.40, -.056,-.024,-.005,.000,-.365,.020,-.088},
 {.011,-.018,.016,.143,-.018,.55, -.037,.004,.043,.028,-.042,.014,-.034}
};
float3 finishColor(float3 c,constant Grade& g){
 Look f=recipes[clamp(g.look,0,9)];
 float y=saturate(luma(c)),mid=4.f*y*(1.f-y);
 float3 ch=c-y;
 float chroma=length(ch);
 // The smooth, broad hue weighting has no hard skin boundary. It includes hands and warm objects.
 float cosine=dot(ch,float3(.793f,-.121f,-.597f))/max(chroma,.00001f);
 float skin=smoothstep(.64f,.98f,cosine)*smoothstep(.007f,.115f,chroma)
            *(1.f-smoothstep(.28f,.47f,chroma))*smoothstep(.08f,.34f,y)*(1.f-smoothstep(.82f,.99f,y));
 float neutral=1.f-smoothstep(.014f,.115f,chroma);
 float dark=1.f-smoothstep(.12f,.56f,y);
 float light=smoothstep(.47f,.93f,y);
 float body=1.f-dark-light;
 float link=.01f*g.skinLink;
 float adapt=mix(1.f,.23f+.53f*link,skin);
 float neutralAdapt=mix(1.f,.009f*g.neutralLink,neutral);
 float amount=.01f*g.amount;
 float base=y+mid*(y-.43f)*g.contrast*.0026f-g.black*.00068f*(1.f-smoothstep(.08f,.53f,y))*smoothstep(0.f,.08f,y);
 float lift=f.low*dark+f.mid*body+f.high*light;
 float delta=mid*(lift*mix(1.f,.55f+.45f*link,skin)+f.contrast*(y-.43f)+skin*f.skinLift);
 // Keep the lit side of a face or a pale shirt in the same key as the set.
 // Reduce the lift from the S-curve above mid-grey for low-key lighting.
 float keyWeight=smoothstep(.40f,.79f,y);
 float lowKey=max(-f.mid,0.f);
 delta-=keyWeight*mid*lowKey*(.92f+.10f*skin);
 delta+=keyWeight*mid*max(f.mid,0.f)*.28f;
 delta-=f.black*(1.f-smoothstep(.10f,.50f,y))*smoothstep(0.f,.11f,y);
 float v=base+amount*delta;
 float shoulder=clamp(.01f*g.soft+f.knee*amount,0.f,1.f);
 float threshold=.94f-.29f*shoulder;
 if(v>threshold){
   float span=1.f-threshold;
   v=mix(v,threshold+span*(1.f-exp(-(v-threshold)/span)),smoothstep(0.f,.8f,shoulder));
 }
 float3 tone=float3(.85f,.0f,-1.06f);
 float tint=dark*f.shadowTemp+body*f.midTemp+light*f.highlightTemp;
 // A soft high-end rolloff keeps light fabrics, metal and lamps close to neutral.
 float3 cast=tone*tint+float3(-.56f,.55f,-.34f)*f.green*(1.f-light);
 cast*=mid*adapt*neutralAdapt*(1.f-.36f*light)*(1.f-.70f*smoothstep(.81f,.99f,y))*(1.f-.52f*smoothstep(.19f,.5f,chroma));
 float3 col=ch*(1.f+.0045f*g.density*mid);
 float3 aligned=float3(.741f,-.152f,-.654f)*length(col);
 col=mix(col,aligned,skin*g.skin*.006f*amount*float(g.look!=0));
 col+=tone*skin*g.complexion*.00096f;
 float chromaScale=mix(f.saturation,f.skinSat,skin);
 col=col*(1.f+amount*chromaScale*(.53f+.47f*mid))+amount*cast;
 col-=luma(col);
 // Smoothly limit saturation near gamut boundaries instead of clipping individual channels.
 v=saturate(v);
 float hi=max(col.r,max(col.g,col.b)),lo=-min(col.r,min(col.g,col.b));
 float fit=min((1.f-v)/max(.000001f,hi),v/max(.000001f,lo));
 return saturate(v+col*saturate(fit));
}
kernel void grade(device const float4* a[[buffer(0)]],device float4* b[[buffer(1)]],constant Grade& g[[buffer(2)]],uint2 id[[thread_position_in_grid]]){
 float4 input=a[id.y*g.ip+id.x];
 float3 c=display(input.rgb,g,true);
 bool manual=g.contrast!=0.f||g.density!=0.f||g.black!=0.f||g.soft!=0.f||g.complexion!=0.f;
 float3 result=(manual||(g.amount>0.f&&g.look>0))?finishColor(c,g):c;
 if(g.view==2||(g.view==1&&id.x<uint(g.w/2)))result=display(input.rgb,g,false);
 b[id.y*g.op+id.x]=float4(result,input.a);
}
