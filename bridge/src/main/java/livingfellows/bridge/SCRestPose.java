// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import org.joml.Quaternionf;
import org.joml.Vector3f;
import zombie.MainThread;
import zombie.characters.IsoPlayer;
import zombie.core.skinnedmodel.animation.AnimationPlayer;
import zombie.core.skinnedmodel.animation.AnimationTrack;

/** A seated, awake patient. The caller owns floor clearance and the blend. */
final class SCRestPose {
    private SCRestPose() {}

    private static void check(boolean ok, String message) {
        if (!ok) throw new IllegalStateException("rest: " + message);
    }

    // Tile-scaled rig space. Left is +X, up is +Y, the front of the body faces -Z.
    private static Vector3f v(float x, float y, float z) {
        return new Vector3f(x,y,z);
    }

    // Keep the live segment length. Aim its endpoint at the specified height ahead of its parent.
    static void forward(SCCarryRig r, String parent, String child, float dx, float height) {
        Vector3f start=r.at(parent);
        float dy=height-start.y;
        float depth2=start.distanceSquared(r.at(child))-dx*dx-dy*dy;
        check(depth2>.001f, "unreachable " + child);
        r.aim(parent,child,v(dx,dy,-(float)Math.sqrt(depth2)));
    }

    private static void leg(SCCarryRig r, String side, float sign, boolean hurt) {
        // The injured leg is supported at the heel with an unlocked knee. The other foot plants.
        forward(r,side+"Thigh",side+"Calf",sign*.050f,hurt?.141f:.326f);
        forward(r,side+"Calf",side+"Foot",sign*(hurt?.021f:.009f),hurt?.080f:.097f);
        forward(r,side+"Foot",side+"Toe0",sign*(hurt?.034f:.011f),hurt?.163f:.009f);
    }

    private static void arm(SCCarryRig r, String side, float sign, boolean brace) {
        String collar=side+"Clavicle", upper=side+"UpperArm", fore=side+"Forearm", hand=side+"Hand";
        // Drop the load-bearing shoulder slightly, independent of the incoming idle shrug.
        Vector3f start=r.at(collar);
        float dy=(brace?.405f:.421f)-start.y;
        float dz=brace?0f:-.022f;
        float width2=start.distanceSquared(r.at(upper))-dy*dy-dz*dz;
        check(width2>.0049f, "shoulder " + side);
        r.aim(collar,upper,v(sign*(float)Math.sqrt(width2),dy,dz));
        if (brace) {
            // Push against the ground behind the hip, with a small natural bend at the elbow.
            Vector3f shoulder=r.at(upper);
            float span=shoulder.distance(r.at(fore))+r.at(fore).distance(r.at(hand))-.014f;
            float drop=shoulder.y-.052f;
            float depth2=span*span-drop*drop-.070f*.070f;
            check(depth2>.005f, "brace reach " + side);
            Vector3f target=shoulder.add(sign*.070f,-drop,(float)Math.sqrt(depth2));
            r.elbow(side,target,v(sign*.65f,0,.90f));
            r.aim(hand,side+"Finger1",v(sign*.099f,-.040f,.066f));
        } else {
            // Rest the free hand across the raised knee and leave the injured leg exposed.
            Vector3f target=r.at(side+"Calf").lerp(r.at(side+"Thigh"),.27f)
                .add(sign*.023f,.101f,0);
            r.elbow(side,target,v(sign*.65f,-1f,.15f));
            r.aim(hand,side+"Finger1",v(-sign*.090f,.002f,-.079f));
        }
    }

    static void compose(SCCarryRig r, boolean rightInjured) {
        int root=r.joint("Bip01");
        int parent=r.parent[root];
        check(parent>=0,"missing model parent");
        // Only the clip root is lowered. Do not move the actor, its collider or its square.
        r.local[root].set(0,.107f,.066f).sub(r.pos[parent]).rotate(new Quaternionf(r.dir[parent]).conjugate());
        r.propagate(root);
        float lean=rightInjured?-1f:1f;
        r.aim("Pelvis","Spine",v(0,.077f,0));
        r.aim("Spine","Spine1",v(lean*.012f,.147f,.069f));
        r.aim("Spine1","Neck",v(0,.176f,.075f));
        r.aim("Neck","Head",v(-lean*.005f,.046f,-.012f));
        for (int sign : new int[]{-1,1}) {
            boolean hurt=(sign<0)==rightInjured;
            String side=sign<0?"R_":"L_";
            leg(r,side,sign,hurt);
            arm(r,side,sign,hurt);
        }
        String hurt=rightInjured?"R_":"L_", well=rightInjured?"L_":"R_";
        check(r.at("Head").y>r.at("Pelvis").y+.39f && r.at("Neck").z>r.at("Pelvis").z+.08f,"torso");
        check(r.at(hurt+"Hand").z>r.at("Pelvis").z+.14f && r.at(hurt+"Hand").y<.061f,"hand");
        check(r.at(well+"Calf").y>r.at(hurt+"Calf").y+.15f &&
            r.at(hurt+"Foot").z<r.at(well+"Foot").z-.10f,"leg separation");
    }

    // Only the paired lift may crossfade from its own outgoing support track.
    static SCCarryRig start(IsoPlayer patient, boolean rightInjured, SCCarryRig neutral, SCCarryRig outgoing) {
        return start(patient,rightInjured,neutral,outgoing,null,null);
    }

    static SCCarryRig start(IsoPlayer patient, boolean rightInjured, SCCarryRig neutral,
                            SCCarryRig outgoing, SCTreadRest tread, SCTreadDrop drop) {
        return start(patient, rightInjured, neutral, outgoing, tread, drop, null);
    }

    static SCCarryRig start(IsoPlayer patient, boolean rightInjured, SCCarryRig neutral,
                            SCCarryRig outgoing, SCTreadRest tread, SCTreadDrop drop, SCBedRest bed) {
        check(bed == null || (tread == null && drop == null && outgoing == null), "conflicting support");
        check(Thread.currentThread()==MainThread.mainThread && patient instanceof SCNativeCompanion,
            "requires the companion on the main thread");
        check(!patient.isAsleep() && !patient.isDead() && !patient.isKnockedDown()
            && !patient.isGrappling() && !patient.isBeingGrappled() && !patient.isDraggingCorpse()
            && !patient.isSitOnGround() && !patient.isSittingOnFurniture() && patient.getVehicle()==null
            && !patient.isMoving() && patient.isCollidable() && patient.getCurrentSquare()!=null,
            "patient not at rest");
        check(patient.hasAnimationPlayer(),"missing animator");
        AnimationPlayer anim=patient.getAnimationPlayer();
        check(anim.isReady() && anim.getMultiTrack()!=null,"animator not ready");
        for (AnimationTrack t : anim.getMultiTrack().getTracks()) {
            if (outgoing != null && t == outgoing.track && outgoing.held()) continue;
            String name=t.getName();
            check(name!=null && !name.equals("LF_Lift") && !name.equals("LF_Supported")
                && !name.startsWith("LF_Rest_"),"overlapping track " + name);
        }
        check(neutral.anim==anim && neutral.n==anim.getNumBones(),"changed skeleton");
        SCCarryRig r=new SCCarryRig(neutral);
        if (tread != null) tread.compose(r,rightInjured);
        else if (bed == null) compose(r,rightInjured);
        try {
            String label = bed != null ? "LF_Rest_Bed_" : tread == null ? "LF_Rest_" : "LF_Rest_Tread_";
            String name = label+(rightInjured?"R":"L");
            if (bed != null) bed.play(r, rightInjured, name);
            else if (tread != null && drop != null) drop.play(r, name);
            else r.play(true, name);
            check(r.held(),"missing rest track");
            return r;
        } catch (RuntimeException | LinkageError failure) {
            if (r.track!=null) r.stop();
            throw failure;
        }
    }
}
