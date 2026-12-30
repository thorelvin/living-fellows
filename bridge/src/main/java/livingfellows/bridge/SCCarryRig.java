// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import org.joml.Quaternionf;
import org.joml.Vector3f;
import org.lwjgl.util.vector.Quaternion;
import java.util.ArrayList;
import java.util.List;
import zombie.core.skinnedmodel.animation.AnimationPlayer;
import zombie.core.skinnedmodel.animation.AnimationTrack;
import zombie.core.skinnedmodel.animation.AnimationClip;
import zombie.core.skinnedmodel.animation.Keyframe;
import zombie.core.skinnedmodel.advancedanimation.AnimBoneWeight;

/** One overlay built from the actor's live skeleton, with no deferred root movement.
 * Joint coordinates are in tile units. +X points left, +Y up and +Z back. */
final class SCCarryRig {
    // The bodies keep separate collision footprints. Only the art leans into the grip.
    static final float GAP=.616f, SUPPORT=.228f;
    final AnimationPlayer anim;
    final int n;
    final int[] parent;
    final Vector3f[] pos, local, scale;
    final Quaternionf[] dir, rel;
    final String[] names;
    private int id;
    private AnimationClip playing;
    AnimationTrack track;
    SCCarryRig(AnimationPlayer ap){
        anim=ap;
        n=ap.getNumBones();
        parent=new int[n];
        pos=new Vector3f[n];local=new Vector3f[n];scale=new Vector3f[n];
        dir=new Quaternionf[n];rel=new Quaternionf[n];names=new String[n];
        org.lwjgl.util.vector.Vector3f p=new org.lwjgl.util.vector.Vector3f(), s=new org.lwjgl.util.vector.Vector3f();
        Quaternion q=new Quaternion();
        for(int i=0;i<n;i++){
            ap.getBoneTransformAt(i).getPRS(p,q,s);
            names[i]=ap.getSkinningData().getBoneAt(i).name;
            parent[i]=ap.getSkinningData().getParentBoneIdx(i);
            if(parent[i]>=i)throw new IllegalStateException("hierarchy "+names[i]);
            pos[i]=new Vector3f();
            local[i]=v(p.x,p.y,p.z).mul(1.5f);
            scale[i]=v(s.x,s.y,s.z);
            dir[i]=new Quaternionf();
            rel[i]=new Quaternionf(q.x,q.y,q.z,q.w).normalize();
        }
        propagate(0);
    }
    // A rest, a brace and a carry are solved from the same neutral skeleton.
    // Never use the folded knees, low hips or twisted shoulders of one pose
    // as the neutral starting lengths/orientations for the next one.
    SCCarryRig(SCCarryRig source) {
        anim = source.anim;
        n = source.n;
        parent = source.parent;
        names = source.names;
        scale = source.scale;
        pos = new Vector3f[n];
        local = new Vector3f[n];
        dir = new Quaternionf[n];
        rel = new Quaternionf[n];
        for (int i = 0; i < n; i++) {
            pos[i] = new Vector3f();
            local[i] = new Vector3f(source.local[i]);
            dir[i] = new Quaternionf();
            rel[i] = new Quaternionf(source.rel[i]);
        }
        propagate(0);
    }
    static Vector3f v(float x,float y,float z){return new Vector3f(x,y,z);}
    static Vector3f from(Vector3f a,Vector3f b){return new Vector3f(b).sub(a);}
    void propagate(int start){
        for(int i=start;i<n;i++){
            int j=parent[i];
            pos[i].set(local[i]);dir[i].set(rel[i]);
            if(j<0)continue;
            pos[i].rotate(dir[j]).add(pos[j]);
            dir[i].premul(dir[j]).normalize();
        }
    }
    int joint(String s){
        int i=anim.getSkinningBoneIndex(s,-1);
        if(i<0)throw new IllegalStateException("missing "+s);
        return i;
    }
    Vector3f at(String s){return new Vector3f(pos[joint("Bip01_"+s)]);}
    void aim(String s,String child, Vector3f ray) {
        int i=joint("Bip01_"+s);
        Vector3f line=from(pos[i],at(child));
        Quaternionf turn=new Quaternionf().rotationTo(line,ray);
        Quaternionf next=new Quaternionf(turn).mul(dir[i]);
        rel[i].set(dir[parent[i]]).conjugate().mul(next).normalize();
        propagate(i);
    }
    void elbow(String side, Vector3f goal, Vector3f pole) {
        chain(side+"UpperArm", side+"Forearm", side+"Hand", goal, pole);
    }
    void chain(String upper, String lower, String hand, Vector3f goal, Vector3f pole) {
        Vector3f origin=at(upper);
        Vector3f ray=from(origin,goal);
        float d=ray.length(), a=origin.distance(at(lower)), b=at(lower).distance(at(hand));
        if(!(d>Math.abs(a-b)+.001f && d<a+b-.001f))throw new IllegalStateException("reach "+upper+d+" limit "+(a+b)+" from "+origin+" to "+goal);
        ray.div(d);
        float x=(a*a+d*d-b*b)/(2*d);
        float radius=(float)Math.sqrt(Math.max(0,a*a-x*x));
        pole.fma(-ray.dot(pole),ray).normalize(radius).fma(x,ray);
        aim(upper,lower,pole);
        aim(lower,hand,from(at(lower),goal));
        if(at(hand).distance(goal)>.002f)throw new IllegalStateException("joint reach");
    }
    static void compose(SCCarryRig h,SCCarryRig a) {
        int root=a.joint("Bip01");
        int parent=a.parent[root];
        a.local[root].set(0,.918f,SUPPORT-GAP).sub(a.pos[parent]).rotate(new Quaternionf(a.dir[parent]).conjugate());
        a.propagate(root);
        h.aim("Spine1","Neck",v(0f,.187f,-.068f));
        a.aim("Spine","Spine1",v(0,.158f,-.031f));
        a.aim("Spine1","Neck",v(0f,.181f,-.069f));
        a.aim("Neck","Head",v(.015f,.042f,-.021f));
        for(int sign : new int[]{-1,1}){
            String s=sign>0?"L_":"R_";
            a.aim(s+"Thigh",s+"Calf",v(sign*.155f,-.092f,-.302f));
            a.aim(s+"Calf",s+"Foot",v(sign*.008f,-.271f,.158f));
            a.aim(s+"Foot",s+"Toe0",v(sign*.012f,-.117f,-.074f));
            Vector3f thigh=a.at(s+"Thigh").lerp(a.at(s+"Calf"),.46f);
            Vector3f grip=thigh.add(sign*.038f,-.056f,GAP+.018f);
            h.elbow(s,grip,v(sign*.45f,0,1));
            h.aim(s+"Hand",s+"Finger1",v(-sign*.102f,.011f,-.047f));
            Vector3f shoulder=h.at(s+"Clavicle").lerp(h.at(s+"UpperArm"),.68f);
            Vector3f hand=shoulder.add(-sign*.025f,-.039f,-GAP-.137f);
            a.elbow(s,hand,v(sign*.18f,1f,0f));
            a.aim(s+"Hand",s+"Finger1",v(-sign*.021f,-.113f,.017f));
        }
    }
    static org.lwjgl.util.vector.Vector3f nativeV(Vector3f v,float f){
        return new org.lwjgl.util.vector.Vector3f(v.x*f,v.y*f,v.z*f);
    }
    void play(boolean lifted){play(lifted,lifted?"LF_Supported":"LF_Lift");}
    void play(boolean lifted,String name){
        ArrayList<Keyframe> frames=new ArrayList<>(n*2);
        for(int i=0;i<n;i++){
            if(!local[i].isFinite() || !rel[i].isFinite())throw new IllegalStateException("unposed "+names[i]);
            for(int step=0;step<2;step++){
                Keyframe k=new Keyframe();
                Quaternionf q=rel[i];
                k.set(nativeV(local[i],1f/1.5f),new Quaternion(q.x,q.y,q.z,q.w),nativeV(scale[i],1));
                k.bone=i;k.boneName=names[i];k.time=step;
                frames.add(k);
            }
        }
        AnimationClip clip=new AnimationClip(1f,frames,name,false);
        start(clip, lifted);
    }

    // One owned clip for the transition. Its time follows the same bounded
    // progress as the footprint. There is no deferred translation or turn.
    void playSequence(String name, SCCarryRig[] keys) {
        int last = keys.length-1;
        ArrayList<Keyframe> frames = new ArrayList<>(n*(last+2));
        for (int i=0; i<n; ++i) {
            for (int j=0; j<=last+1; ++j) {
                SCCarryRig source = keys[Math.min(j,last)];
                Vector3f p = source.local[i];
                Quaternionf q = source.rel[i];
                if (!p.isFinite() || !q.isFinite()) throw new IllegalStateException("invalid " + names[i]);
                Keyframe k = new Keyframe();
                k.set(nativeV(p, 1f/1.5f), new Quaternion(q.x,q.y,q.z,q.w), nativeV(scale[i],1));
                k.bone = i;
                k.boneName = names[i];
                k.time = j/(float)last;
                frames.add(k);
            }
        }
        start(new AnimationClip((last+1f)/last, frames, name, false), true);
        track.setSpeedDelta(0f);
        track.setBlendWeight(1f);
    }

    private void start(AnimationClip clip, boolean lifted) {
        track = anim.startClip(clip, true, 1f);
        if (track == null) throw new IllegalStateException("pose unavailable");
        playing = clip;
        id = track.getId();
        track.priority=30;
        AnimBoneWeight w=new AnimBoneWeight(lifted?"Dummy01":"Bip01_Spine1",1f);
        w.includeDescendants=true;
        track.setBoneWeights(List.of(w));
        track.initBoneWeights(anim.getSkinningData());
        track.setUseDeferredMovement(false);track.setUseDeferredRotation(false);
        track.setBlendFieldWeight(1);track.setBlendWeight(.002f);
    }
    private boolean ownsTrack() {
        return track != null && track.getId() == id && track.getClip() == playing
            && anim.getMultiTrack() != null && anim.getMultiTrack().getIndexOfTrack(track) >= 0;
    }

    boolean held() {
        return ownsTrack() && track.isPlaying;
    }

    boolean stop() {
        if (!ownsTrack()) return false;
        AnimationTrack ours = track;
        anim.getMultiTrack().removeTrack(ours);
        track = null;
        playing = null;
        return anim.getMultiTrack().getIndexOfTrack(ours) < 0;
    }
}
