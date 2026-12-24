
#include "metal_shim.h"
#include "floor.inc"
// args: table.ppm stone.ppm out.ppm W H scale  camera(4) view(4) lens(4) tilt(2) table(4) middle  area(4)
static metal::texture2d<half> load(const char*p){metal::texture2d<half> t;FILE*f=fopen(p,"rb");int m;if(!f||fscanf(f,"P6 %d %d %d",&t.w,&t.h,&m)!=3)exit(2);fgetc(f);size_t n=3u*(size_t)t.w*t.h;unsigned char*b=(unsigned char*)malloc(n);if(fread(b,1,n,f)!=n)exit(3);t.px=b;fclose(f);return t;}
int main(int c,char**v){ auto T=load(v[1]),St=load(v[2]);int W=atoi(v[4]),H=atoi(v[5]);float s=atof(v[6]);float a[32];for(int i=7;i<c;i++)a[i-7]=atof(v[i]);
 float4 cam=mk4(a[0],a[1],a[2],a[3]),view=mk4(a[4],a[5],a[6],a[7]),lens=mk4(a[8],a[9],a[10],a[11]);float2 tilt=mk2(a[12],a[13]);float4 tab=mk4(a[14],a[15],a[16],a[17]);
 std::vector<unsigned char> o; long cov=0,bad=0;
 for(int y=0;y<H*s;y++)for(int x=0;x<W*s;x++){float2 pos=mk2((x+.5f)/s,(y+.5f)/s);float3 col=mk3(.45f,.55f,.36f);
  float2 p=garden::unrolled(pos,view,lens);
  if(a[21]>a[19]&&p.x>=a[18]&&p.y>=a[19]&&p.x<=a[20]&&p.y<=a[21]){half4 q=gardenPedestal(pos,St,cam,view,lens,tilt,a[22]);if(!(q.w>=0&&q.x>=0&&q.x<=q.w*1.2f+.01f))bad++;if(q.w>0)cov++;col=col*(1-q.w)+q.xyz;}
  float up=(view.z-p.y)/cam.w;if(tilt.x-up*tilt.y>.001f){float3 g=garden::surface(p,cam,view,tilt,tab.y);if(::fabsf(g.x)<=tab.x&&g.y>=tab.z&&g.y<=tab.w&&g.z>0){half4 q=gardenTableTop(pos,T,cam,view,lens,tilt,tab);col=q.xyz;}}
  for(int k=0;k<3;k++){float z=metal::clamp(col[k],0,1);o.push_back((unsigned char)(z*255));}}
 FILE*f=fopen(v[3],"wb");fprintf(f,"P6 %d %d 255\n",(int)(W*s),(int)(H*s));fwrite(o.data(),1,o.size(),f);fclose(f);printf("pedestal pixels %ld, odd values %ld\n",cov,bad);
 // exercise the floor too, on a plain atlas
 half4 q=gardenFloor(mk2(200,800),St,cam,view,lens,tilt,mk4(8,8,200,200),mk4(216,8,200,200),mk2(512,512));printf("floor sample %.2f %.2f %.2f %.2f\n",q.x,q.y,q.z,q.w);}
