// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import org.joml.Quaternionf;
import zombie.iso.IsoGridSquare;
import zombie.iso.SpriteDetails.IsoObjectType;
import zombie.characters.IsoPlayer;
import static livingfellows.bridge.SCCarryRig.v;

/**
 * The patient stays where the last verified support step ended. Only a
 * stopped carry can arm this transient rest. No grip or world references
 * are retained and no actor, position, path or square is changed here.
 */
final class SCTreadRest {
    private static final IsoObjectType[] W = {
        IsoObjectType.stairsTW, IsoObjectType.stairsMW, IsoObjectType.stairsBW };
    private static final IsoObjectType[] N = {
        IsoObjectType.stairsTN, IsoObjectType.stairsMN, IsoObjectType.stairsBN };
    private static final float SCALE = (float)Math.sqrt(6.0);

    final float x,y,z;
    final int facing;
    private final int level, index;
    private float hand, soundHeel, injuredHeel;

    private SCTreadRest(SCNativeCompanion a, int i, int axis) {
        x=a.getX(); y=a.getY(); z=a.getZ();
        level=a.getCurrentSquare().getZ();
        index=i;
        facing=axis;
    }

    // Caller already verified exact membership and a committed transfer.
    static SCTreadRest at(SCNativeCompanion a) {
        IsoGridSquare q=a.getCurrentSquare();
        if (q==null || !q.HasStairs()) return null;
        IsoObjectType type=q.getStairs();
        for(int i=0;i<3;i++) {
            if (type==W[i] || type==N[i]) return new SCTreadRest(a,i,type==W[i]?0:1);
        }
        return null;
    }

    private float floor(SCNativeCompanion a, float offset) {
        float u=x+(facing==0?offset:0), v=y+(facing==1?offset:0);
        int ix=(int)Math.floor(u), iy=(int)Math.floor(v);
        int i=index+(facing==0?ix-(int)Math.floor(x):iy-(int)Math.floor(y));
        if (i < -1 || i > 3) return Float.NaN;
        // A contact precisely at the upper edge belongs to the landing.
        // Never reinterpret the actor's own tile this way.
        if (offset<0 && i==0 && (facing==0 ? u==ix : v==iy)) {
            if (facing==0) { u=Math.nextDown(u); --ix; }
            else { v=Math.nextDown(v); --iy; }
            i=-1;
        }
        int base=i<0 ? level+1 : level;
        IsoGridSquare q=a.getCell().getGridSquare(ix,iy,base);
        if (q==null || q.getChunk()==null || q.hasSlopedSurface() || q.getVehicleContainer()!=null || !q.TreatAsSolidFloor() || q.isSolid() || q.isSolidTrans()
                || q.haveFire() || q.getBrokenGlass()!=null || q.isVehicleIntersecting()
                || !q.getStaticMovingObjects().isEmpty()) return Float.NaN;
        if (i<0 || i==3) {
            if (q.HasStairs()) return Float.NaN;
        } else if (!q.HasStairs() || q.getStairs()!=(facing==0?W:N)[i]) return Float.NaN;
        float height=q.getApparentZ(u-ix,v-iy);
        return Math.floor(height)==base ? (height-z)*SCALE : Float.NaN;
    }

    boolean refresh(SCNativeCompanion a) {
        IsoGridSquare q=a.getCurrentSquare();
        if (q==null || a.getCell()==null || a.getMovingSquare()!=q || a.square!=q
                || a.getSquare()!=q || q.getZ()!=level || q.getX()!=Math.floor(x) || q.getY()!=Math.floor(y)
                || a.getX()!=x || a.getY()!=y || !(Math.abs(a.getZ()-z)<=.002f)
                || a.getCell().getGridSquare(q.getX(),q.getY(),level)!=q) return false;
        float cross=facing==0 ? y-q.getY() : x-q.getX();
        if (!(cross>=.32f && cross<=.68f && Math.abs(floor(a,0f))<=.005f)) return false;
        float up=floor(a,-.108f), down=floor(a,.161f), hurt=floor(a,.231f);
        if (!(up>=-.002f && up<=.145f && down>=-.20f && down<=.002f
                && hurt>=-.267f && hurt<=down+.002f)) return false;
        hand=up+.056f;
        soundHeel=down+.085f;
        injuredHeel=hurt+.085f;
        return true;
    }

    // Ordinary eligibility, pair geometry and the supervisor still apply.
    // Only an aligned rescuer can re-lift in place. Never correct an ID,
    // claim an unregistered person or resume a path.
    boolean aligned(SCNativeCompanion a, IsoPlayer h) {
        if (!refresh(a)) return false;
        float dx=h.getX()-x, dy=h.getY()-y;
        return Math.abs(Math.hypot(dx,dy)-SCCarryRig.GAP)<=.070
                && Math.abs(facing==0 ? dy : dx)<=.045f && Math.abs(h.getZ()-z)<=.32f;
    }

    void compose(SCCarryRig r, boolean right) {
        int root=r.joint("Bip01"), parent=r.parent[root];
        if (parent < 0) throw new IllegalStateException("missing model parent");
        r.local[root].set(0,.123f,-.004f).sub(r.pos[parent]).rotate(new Quaternionf(r.dir[parent]).conjugate());
        r.propagate(root);
        r.aim("Pelvis","Spine",v(0,.077f,0));
        r.aim("Spine","Spine1",v(0,.150f,.008f));
        r.aim("Spine1","Neck",v(0,.178f,-.016f));
        r.aim("Neck","Head",v(0,.042f,-.024f));
        for (int sign : new int[]{-1,1}) {
            String s=sign<0?"R_":"L_";
            boolean hurt=(sign<0)==right;
            r.chain(s+"Thigh",s+"Calf",s+"Foot",
                    v(sign*(hurt?.137f:.124f),hurt?injuredHeel:soundHeel,hurt?-.231f:-.161f),
                    v(sign*.10f,1f,-1f));
            r.aim(s+"Foot",s+"Toe0",v(sign*.021f,.105f,-.083f));
            var collar=r.at(s+"Clavicle");
            float dy=.415f-collar.y, dz=.004f-collar.z;
            float width2=collar.distanceSquared(r.at(s+"UpperArm"))-dy*dy-dz*dz;
            if (!(width2>.001f)) throw new IllegalStateException("brace collar");
            r.aim(s+"Clavicle",s+"UpperArm",v(sign*(float)Math.sqrt(width2),dy,dz));
            r.elbow(s,v(sign*.194f,hand,.108f),v(sign,.16f,1.05f));
            r.aim(s+"Hand",s+"Finger1",v(sign*.078f,-.028f,-.024f));
        }
    }
}
