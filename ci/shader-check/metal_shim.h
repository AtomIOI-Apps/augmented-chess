
#pragma once
#include <cmath>
#include <vector>
#include <cstdio>
#include <cstdlib>
typedef float half;
typedef float float2 __attribute__((ext_vector_type(2)));
typedef float float3 __attribute__((ext_vector_type(3)));
typedef float float4 __attribute__((ext_vector_type(4)));
typedef float2 half2; typedef float3 half3; typedef float4 half4;
static inline float2 mk2(float a){float2 r;r.x=a;r.y=a;return r;}
static inline float2 mk2(float a,float b){float2 r;r.x=a;r.y=b;return r;}
static inline float2 mk2(float2 a){return a;}
static inline float3 mk3(float a){float3 r;r.x=a;r.y=a;r.z=a;return r;}
static inline float3 mk3(float a,float b,float c){float3 r;r.x=a;r.y=b;r.z=c;return r;}
static inline float3 mk3(float3 a){return a;}
static inline float4 mk4(float a,float b,float c,float d){float4 r;r.x=a;r.y=b;r.z=c;r.w=d;return r;}
static inline float4 mk4(float3 a,float d){return mk4(a.x,a.y,a.z,d);}
namespace metal {
inline float clamp(float x,float a,float b){return fminf(fmaxf(x,a),b);}
inline float mix(float a,float b,float t){return a+(b-a)*t;}
inline float3 mix(float3 a,float3 b,float t){return a+(b-a)*t;}
inline float smoothstep(float a,float b,float x){float t=clamp((x-a)/(b-a),0,1);return t*t*(3-2*t);}
inline float max(float a,float b){return fmaxf(a,b);} inline float min(float a,float b){return fminf(a,b);}
inline int min(int a,int b){return a<b?a:b;} inline int max(int a,int b){return a>b?a:b;}
inline float3 max(float3 a,float3 b){return mk3(fmaxf(a.x,b.x),fmaxf(a.y,b.y),fmaxf(a.z,b.z));}
inline float3 min(float3 a,float3 b){return mk3(fminf(a.x,b.x),fminf(a.y,b.y),fminf(a.z,b.z));}
inline float sign(float x){return x>0?1.f:x<0?-1.f:0.f;}
inline float fabs(float x){return ::fabsf(x);} inline float sqrt(float x){return ::sqrtf(x);}
inline float sin(float x){return ::sinf(x);} inline float cos(float x){return ::cosf(x);}
inline float atan2(float a,float b){return ::atan2f(a,b);} inline float log2(float x){return ::log2f(x);}
inline float floor(float x){return ::floorf(x);} inline float2 floor(float2 a){return mk2(::floorf(a.x),::floorf(a.y));}
inline float dot(float2 a,float2 b){return a.x*b.x+a.y*b.y;} inline float dot(float3 a,float3 b){return a.x*b.x+a.y*b.y+a.z*b.z;}
inline float length(float2 a){return ::sqrtf(dot(a,a));} inline float length(float3 a){return ::sqrtf(dot(a,a));}
inline float2 normalize(float2 a){return a/length(a);} inline float3 normalize(float3 a){return a/length(a);}
enum class coord{normalized}; enum class address{clamp_to_edge,mirrored_repeat}; enum class filter{linear};
struct sampler{address a; constexpr sampler(coord,address m,filter):a(m){}};
struct level{float v; explicit level(float x):v(x){}};
template<class T> struct texture2d{
 int w=1,h=1; const unsigned char*px=nullptr;
 static int wrap(int i,int n,address m){ if(m==address::clamp_to_edge) return i<0?0:i>=n?n-1:i; int p=2*n; i=((i%p)+p)%p; return i<n?i:p-1-i; }
 half4 at(int x,int y,address m)const{ const unsigned char*q=&px[3*(wrap(y,h,m)*(size_t)w+wrap(x,w,m))]; return mk4(q[0]/255.f,q[1]/255.f,q[2]/255.f,1.f);}
 half4 sample(sampler s,float2 uv,level)const{ float x=uv.x*w-.5f,y=uv.y*h-.5f; int i=(int)::floorf(x),j=(int)::floorf(y); float f=x-i,g=y-j;
  return (at(i,j,s.a)*(1-f)+at(i+1,j,s.a)*f)*(1-g)+(at(i,j+1,s.a)*(1-f)+at(i+1,j+1,s.a)*f)*g; }
};
}
