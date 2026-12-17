// Offline diagnostic: run the shared pose engine on a RAGE-native-convention synthetic skeleton
// and report how much evaluate() post-processing alters the clip's arm/clavicle/hand frames.
#include "../../VI-Katana/src/pose_core.hpp"
#include <cstdio>
#include <cstdlib>
#include <cmath>
#include <string>
#include <vector>
#include <algorithm>

using namespace vip;

struct FB { std::string name; int parent; V3 pos; V3 dir; };
static Q qz(float deg){ float h=deg*3.14159265f/360.0f; return {0,0,std::sin(h),std::cos(h)}; }
static float ang(V3 a, V3 b){ float d=std::max(-1.0f,std::min(1.0f,dot(norm(a),norm(b)))); return std::acos(d)*57.29578f; }
static float qang(Q a, Q b){ float d=std::fabs(qdot(qnorm(a),qnorm(b))); return 2.0f*std::acos(std::min(1.0f,d))*57.29578f; }

static std::vector<FB> make_bones(){
    std::vector<FB> b;
    auto add=[&](const std::string& n,int p,V3 pos,V3 dir){ b.push_back({n,p,pos,norm(dir)}); return (int)b.size()-1; };
    const int root=add("SKEL_ROOT",-1,{0,0,1.0f},{0,0,1});
    const int pel=add("SKEL_Pelvis",root,{0,0,1.0f},{0,0,-1});
    const int sr=add("SKEL_Spine_Root",root,{0,0,1.0f},{0,0,1});
    int prev=sr; float z=1.05f;
    for(int i=0;i<3;++i){ prev=add("SKEL_Spine"+std::to_string(i),prev,{0,0,z},{0,0,1}); z+=0.14f; }
    const int sp3=prev;
    const int neck=add("SKEL_Neck_1",sp3,{0,0,z},{0,0,1});
    add("SKEL_Head",neck,{0,0,z+0.1f},{0,0,1});
    for(int side=0;side<2;++side){
        const char* s=side==0?"L":"R"; const float sx=side==0?-1.0f:1.0f;
        const float sh=z-0.05f;
        const int cl=add(std::string("SKEL_")+s+"_Clavicle",sp3,{sx*0.03f,0,sh},{sx,0,0});
        const int ua=add(std::string("SKEL_")+s+"_UpperArm",cl,{sx*0.18f,0,sh},{sx,0,0});
        const int fa=add(std::string("SKEL_")+s+"_Forearm",ua,{sx*0.46f,0,sh},{sx,0,0});
        const int ha=add(std::string("SKEL_")+s+"_Hand",fa,{sx*0.71f,0,sh},{sx,0,0});
        for(int f=0;f<5;++f){
            int fp=ha;
            for(int j=0;j<3;++j){
                V3 pos{sx*(0.79f+0.04f*j),0,sh};
                fp=add(std::string("SKEL_")+s+"_Finger"+std::to_string(f)+std::to_string(j),fp,pos,{sx,0,0});
            }
        }
        const int th=add(std::string("SKEL_")+s+"_Thigh",pel,{sx*0.1f,0,0.95f},{0,0,-1});
        const int ca=add(std::string("SKEL_")+s+"_Calf",th,{sx*0.1f,0,0.5f},{0,0,-1});
        const int fo=add(std::string("SKEL_")+s+"_Foot",ca,{sx*0.1f,0,0.08f},{0,0.95f,-0.3f});
        add(std::string("SKEL_")+s+"_Toe0",fo,{sx*0.1f,0.128f,0.05f},{0,1,0});
    }
    return b;
}

// Native RAGE roll conventions at T-pose (arms out, palms down).
static Q native_world_rot(const FB& fb){
    const V3 X=fb.dir;
    auto colq=[&](V3 Y){ V3 Z=cross(X,Y); return from_columns(X,Y,Z); };
    const std::string& n=fb.name;
    if(n=="SKEL_ROOT") return {0,0,0,1};
    if(n=="SKEL_Pelvis") return from_columns({0,0,-1},{0,1,0},{1,0,0});
    if(n.find("_Thigh")!=std::string::npos || n.find("_Calf")!=std::string::npos)
        return from_columns({0,0,-1},{0,1,0},{1,0,0});
    if(n.find("_Foot")!=std::string::npos || n.find("_Toe0")!=std::string::npos){
        // foot/toe: Y = up-ish perpendicular to X, Z = right
        V3 up{0,0,1}; V3 Y=norm(up-X*dot(up,X)); V3 Z=cross(X,Y); return from_columns(X,Y,Z);
    }
    if(n.find("_Clavicle")!=std::string::npos){
        // X toward shoulder, Y fwd, Z = X x Y
        V3 Y{0,1,0}; return colq(Y);
    }
    if(n.find("_UpperArm")!=std::string::npos || n.find("_Forearm")!=std::string::npos){
        V3 Y{0,1,0}; // elbow bend axis +Z = X x Y: L arm X=-x -> Z=-z(down), R arm X=+x -> Z=+z(up)
        return colq(Y);
    }
    if(n.find("_Hand")!=std::string::npos){
        // palm normal world = down; L hand Z_local=+palm=down, R hand Z_local=-palm=up
        bool isL = n.find("_L_")!=std::string::npos;
        V3 Z = isL ? V3{0,0,-1} : V3{0,0,1};
        V3 Y=cross(Z,X);
        return from_columns(X,Y,Z);
    }
    if(n.find("_Finger")!=std::string::npos){
        // local Z = palm x finger; palm down (0,0,-1), finger along X
        V3 p{0,0,-1}; V3 Z=norm(cross(p,X)); V3 Y=cross(Z,X);
        return from_columns(X,Y,Z);
    }
    // spine, neck, head: X up, Y fwd, Z left
    V3 Y{0,1,0}; V3 Z=cross(X,Y); return from_columns(X,Y,Z);
}

int main(int argc, char** argv){
    if(argc<2){ std::puts("usage: diag_pose <clip.vian> [fa_tw_deg]"); return 2; }
    float fa_tw = argc>2 ? (float)atof(argv[2]) : -1.9f;
    Clip clip; std::string err; std::wstring wp(argv[1], argv[1]+std::strlen(argv[1]));
    if(!clip.load(wp.c_str(), err)){ std::printf("load fail %s\n", err.c_str()); return 1; }
    std::vector<FB> fb=make_bones(); int n=(int)fb.size();
    std::vector<Q> wr(n); std::vector<V3> wp_pos(n);
    for(int i=0;i<n;++i){ wr[i]=native_world_rot(fb[i]); wp_pos[i]=fb[i].pos; }
    Skeleton s; s.parent.resize(n); s.bind_rot.resize(n); s.bind_pos.resize(n);
    for(int i=0;i<n;++i){
        int p=fb[i].parent; s.parent[i]=p;
        s.bind_rot[i]= p<0 ? wr[i] : qnorm(mul(conj(wr[p]), wr[i]));
        s.bind_pos[i]= p<0 ? wp_pos[i] : rotate(conj(wr[p]), wp_pos[i]-wp_pos[p]);
    }
    s.entry_bone.assign(clip.entries.size(), -1);
    for(size_t e=0;e<clip.entries.size();++e)
        for(int i=0;i<n;++i)
            if(joaat(fb[i].name.c_str())==clip.entries[e].tag || (clip.entries[e].alt_tag && joaat(fb[i].name.c_str())==clip.entries[e].alt_tag))
                s.entry_bone[e]=i;
    Retarget r;
    if(!r.prepare(clip, s)){ std::printf("prepare fail %s\n", r.note.c_str()); return 1; }
    // Force the real GTA VI forearm bind twist path if requested
    if(std::fabs(fa_tw)>0.01f){ r.arm_fa_rest_twist[0]=-fa_tw*3.14159265f/180.0f; r.arm_fa_rest_twist[1]=fa_tw*3.14159265f/180.0f; }
    std::printf("%s: mapped=%d write=%zu hinge=(%d,%d) fa_tw=(%.1f,%.1f) workdir=%s\n", argv[1], r.mapped, r.write.size(),
        (int)r.arm_hinge_ok[0],(int)r.arm_hinge_ok[1], r.arm_fa_rest_twist[0]*57.29578f, r.arm_fa_rest_twist[1]*57.29578f,
        clip.version>=3?"v3":"v2");
    // sample frames
    const char* groups[] = {"Clavicle","UpperArm","Forearm","Hand","Thigh","Calf","Foot","Toe0","Spine","Head","Pelvis"};
    std::vector<float> maxd(std::size(groups),0), sumd(std::size(groups),0); std::vector<int> cnt(std::size(groups),0);
    float maxLocalHandChange=0, sumLocalHandChange=0; int nHand=0;
    float maxDirChange[4]={0,0,0,0}; std::string dirNames[4]={"UpperArm","Forearm","Hand","Clavicle"};
    for(uint32_t f=0; f<clip.frames; ++f){
        float t=f/clip.fps; std::vector<Q> rot; std::vector<V3> pos;
        r.evaluate(clip, s, t, rot, pos);
        // reconstruct world for written bones
        std::vector<Q> w(n); std::vector<int> first(n,0);
        for(size_t i=0;i<r.write.size();++i){
            int b=r.write[i]; int p=s.parent[b];
            Q pw = p<0 ? Q{} : (r.in_write[p] ? w[p] : r.idle_world_rot[p]);
            // root might be in write? in_write root? root has no parent; if p<0 pw identity
            w[b]=qnorm(mul(pw, rot[i]));
        }
        V3 off; std::vector<Q> cw; clip.sample(t,off,cw);
        for(size_t e=0;e<clip.entries.size();++e){
            int b=s.entry_bone[e]; if(b<0) continue;
            Q want=qnorm(mul(r.basis, cw[e]));
            float d=qang(w[b], want);
            std::string nm=fb[b].name;
            for(size_t g=0;g<std::size(groups);++g){
                if(nm.find(groups[g])!=std::string::npos){ maxd[g]=std::fmax(maxd[g],d); sumd[g]+=d; cnt[g]++; break; }
            }
            for(int k=0;k<4;++k){
                if(nm.find(dirNames[k])!=std::string::npos){
                    float da=ang(rotate(w[b],V3{1,0,0}), rotate(want,V3{1,0,0}));
                    maxDirChange[k]=std::fmax(maxDirChange[k],da);
                }
            }
        }
    }
    std::printf("  world rotation change vs raw clip (mean/max deg):\n");
    for(size_t g=0;g<std::size(groups);++g)
        if(cnt[g]) std::printf("    %-10s mean %5.2f max %5.2f\n", groups[g], sumd[g]/cnt[g], maxd[g]);
    std::printf("  bone direction max change: UpperArm %.2f Forearm %.2f Hand %.2f Clavicle %.2f deg\n",
        maxDirChange[0],maxDirChange[1],maxDirChange[2],maxDirChange[3]);
    (void)maxLocalHandChange;(void)sumLocalHandChange;(void)nHand;
    return 0;
}
