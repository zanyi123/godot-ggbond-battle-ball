"""Build five 33-joint skins from the project's rplayer GLBs, preserving UVs.
Run python tools/rig_origin.py, then Godot --headless -s res://tools/pack_origin.gd.
Coordinates in the measurement table are fractions of rest height, positive Z forward.
"""
import io
import json
import struct
from pathlib import Path

import numpy as np
from PIL import Image
from scipy.sparse import coo_matrix

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / ".godot/origin-skins"
# height, center, pelvis, thigh X, ankle X, knee, neck, shoulder, elbow, wrist
PROFILES = [
    (151, 0, .492, .047, .040, .277, .840, (.107,.782,-.016),(.250,.772,-.016),(.371,.772,-.011)),
    (165, 0, .487, .067, .085, .265, .840, (.150,.779,-.023),(.288,.764,-.024),(.405,.760,-.015)),
    (149,-.041, .50, .045, .029, .269, .808, (.086,.772,.011),(.202,.737,.007),(.308,.731,.014)),
    (147, 0, .49, .053, .083, .273, .805, (.084,.742,.012),(.111,.618,.012),(.140,.504,.018)),
    (136, 0, .46, .043, .036, .250, .755, (.077,.690,.018),(.170,.641,.012),(.276,.590,.016)),
]


def smooth(a,b,x):
    u = np.clip((x-a)/(b-a),0,1)
    return u*u*(3-2*u)


def bind(vertices, faces, index):
    height,center,hip,leg,ankle,knee,neck,shoulder,elbow,wrist = PROFILES[index-1]
    vertices[:,0] -= center
    x,y,z = vertices.T
    u = np.abs(x)
    nodes, joints, weights = [], [], []
    _,ids = np.unique(np.round(vertices,5),axis=0,return_inverse=True)
    ids=ids.ravel()
    f=ids[faces]
    graph=coo_matrix((np.ones(f.size),(f.ravel(),np.roll(f,1,axis=1).ravel()))).tocsr()
    graph=graph+graph.T
    graph.data[:]=1

    def surface_region(inside,outside):
        # Distances along the mesh separate the coat, sleeves, legs and ponytail.
        from scipy.sparse.csgraph import dijkstra
        a=dijkstra(graph,indices=np.unique(ids[inside]),min_only=True)[ids]
        b=dijkstra(graph,indices=np.unique(ids[outside]),min_only=True)[ids]
        return smooth(-2,2,np.minimum(b,300)-np.minimum(a,300))

    def joint(name,pt,parent=-1,w=None):
        pt = np.array(pt)*[-height,height,-height]
        offset = pt if parent==-1 else pt-joints[parent]
        if parent!=-1:
            nodes[parent].setdefault("children",[]).append(len(nodes))
        nodes.append(dict(name=name,translation=offset.tolist()))
        joints.append(pt)
        weights.append(np.zeros(len(x)) if w is None else w)
        return len(nodes)-1

    # Keep hair, cape and skirt independent of the nearest anatomical limb.
    arm = smooth(shoulder[0]-.035,shoulder[0]+.045,u)
    arm *= smooth(shoulder[1]-.093,shoulder[1]-.025,y)
    head = smooth(neck-.025,neck+.022,y)
    if index==3:
        hair = surface_region((z<-.035)&(y>.67), (z>-.019)|(y<.655))
        hair = np.maximum(hair, (u>.122)&(y>.713)&(z<-.022))
        arm *= (1-hair)*smooth(.829,.777,y)
        head = np.maximum(hair,head)
    if index==4:
        sleeve=surface_region((u>.108)&(y>.457)&(y<.62)&(z>-.025), (u<.076)|(y<.425)|(y>.695)|(z<-.056))
        arm = sleeve*smooth(.719,.620,y)
        arm *= smooth(.439,.461,y)*smooth(-.056,-.027,z)
    if index==5:
        arm = smooth(.058,.117,u)*smooth(.49,.56,y)*smooth(.75,.67,y)
        arm *= smooth(-.047,-.016,z)
        head = np.maximum(head, smooth(.68,.76,y)*smooth(-.025,-.062,z))
    arm *= 1-head
    # Beyond the shoulder the entire detached sleeve / hand must follow the arm.
    # A height falloff here stretches the thumb back toward the T pose.
    if index in (1,2):
        arm=np.maximum(arm,smooth(shoulder[0]-.013,shoulder[0]+.054,u))
        head=np.minimum(head,1-arm)
    elif index==3:
        arm=np.maximum(arm,smooth(.244,.26,u))
        head=np.minimum(head,1-arm)
    elif index==4:
        fingers=(u>.113)&(y>.427)&(y<.513)&(z>-.032)
        arm[fingers]=1
    elif index==5:
        sleeve=smooth(.117,.154,u)*smooth(.722,.664,y)
        arm=np.maximum(arm,sleeve)
        head=np.minimum(head,1-arm)
    thigh = smooth(hip+.053,hip-.054,y)
    if index==4:
        legs=surface_region((u<.095)&(u>.055)&(y<.34)&(z>-.04), (u>.123)|(z<-.078)|(y>.50))
        thigh *= np.maximum(smooth(.26,.47,y)*.48,legs)
    elif index==5:
        skirt = smooth(.27,.326,y)*smooth(.036,.067,np.hypot(x,z-.015))
        thigh *= 1-.64*skirt
    thigh *= 1-arm
    torso = np.maximum(0,1-thigh-head-arm)
    a = smooth(hip+.012,hip+.104,y)
    b = smooth(hip+.106,hip+.192,y)
    c = smooth(hip+.193,shoulder[1],y)
    h = joint("Hips",(0,hip,0),w=torso*(1-a))
    sp = joint("Spine",(0,hip+.06,0),h,torso*(a-b))
    mid = joint("Spine1",(0,hip+.138,0),sp,torso*(b-c))
    chest = joint("Spine2",(0,shoulder[1]-.045,0),mid,torso*c)
    n = joint("Neck",(0,neck-.021,0),chest)
    skull = joint("Head",(0,neck,.008),n,head)
    joint("HeadTop_End",(0,1,0),skull)
    # Small overlap near the inseam. Keep boot vertices on their own leg.
    left = smooth(-.004,.004,x)
    for sign,prefix in [(1,"Left"),(-1,"Right")]:
        side = left if sign==1 else 1-left
        def xyz(pt):
            return (sign*pt[0],pt[1],pt[2])
        def along(p,q):
            delta=np.subtract(q,p)
            return ((u-p[0])*delta[0]+(y-p[1])*delta[1]+(z-p[2])*delta[2])/np.linalg.norm(delta)
        wa = arm*side
        bend = smooth(-.037,.037,along(shoulder,elbow)-np.linalg.norm(np.subtract(shoulder,elbow)))
        palm = smooth(-.022,.022,along(elbow,wrist)-np.linalg.norm(np.subtract(elbow,wrist)))
        clav = joint(prefix+"Shoulder",xyz((.042,shoulder[1],0)),chest)
        upper = joint(prefix+"Arm",xyz(shoulder),clav,wa*(1-bend))
        fore = joint(prefix+"ForeArm",xyz(elbow),upper,wa*bend*(1-palm))
        hand = joint(prefix+"Hand",xyz(wrist),fore,wa*bend*palm)
        joint(prefix+"Hand_End",xyz(np.array(wrist)+.6*np.subtract(wrist,elbow)),hand)
        wl = thigh*side
        shin = smooth(knee+.046,knee-.046,y)
        foot = smooth(.101,.048,y)
        up = joint(prefix+"UpLeg",xyz((leg,hip,0)),h,wl*(1-shin))
        lower = joint(prefix+"Leg",xyz(((leg+ankle)/2,knee,.016)),up,wl*(shin-foot))
        shoe = joint(prefix+"Foot",xyz((ankle,.065,.002)),lower,wl*foot)
        toe = joint(prefix+"ToeBase",xyz((ankle,.022,.075)),shoe)
        joint(prefix+"Toe_End",xyz((ankle,.02,.11)),toe)
        joint(prefix+"ArmTwist",xyz(np.add(elbow,shoulder)/2),upper)
        joint(prefix+"ForeArmTwist",xyz(np.add(elbow,wrist)/2),fore)
        joint(prefix+"LegTwist",xyz((ankle,.17,0)),lower)
    # Diffuse over welded surface neighbours, including the duplicate UV seams.
    w=np.array(weights).T
    dense=np.zeros((ids.max()+1,len(joints)))
    np.add.at(dense,ids,w)
    dense/=np.maximum(1e-8,dense.sum(axis=1,keepdims=True))
    degree=np.maximum(1,graph.sum(axis=1).A)
    for _ in range(8):
        dense=.56*dense+.44*(graph@dense)/degree
    w=dense[ids]
    # Separate reconstructed sleeves from the cape and flaming ponytail where
    # their surfaces were welded. Hard assignment prevents long ribbons on reach.
    if index in (3,4):
        arm_ids=[8,9,10,21,22,23]
        region=(u>.121)&(y>.70) if index==3 else ((y<.625)&(y>.38))
        total=w[:,arm_ids].sum(axis=1)
        mask=region&(total>.52)
        if index==4:
            mask |= fingers
        w[mask] *= np.isin(np.arange(w.shape[1]),arm_ids)
        w[region&~mask] *= ~np.isin(np.arange(w.shape[1]),arm_ids)
        cut=(mask[faces].any(axis=1)&(region&~mask)[faces].any(axis=1))
        faces[cut]=faces[cut,:1]
    # Keep shoe soles rigid after detaching the tiny bridge left by reconstruction.
    for side,foot_idx in [(1,14),(-1,27)]:
        mask=(x*side>=0)&(y<.068)
        w[mask,:]=0
        w[mask,foot_idx]=1
    best=np.argsort(-w,axis=1)[:,:4]
    w=np.take_along_axis(w,best,axis=1)
    assert np.min(w.sum(axis=1))>0 and len(joints)==33
    w/=w.sum(axis=1,keepdims=True)
    inverse=np.tile(np.eye(4),(len(joints),1,1))
    inverse[:,3,:3]=-np.array(joints)
    return nodes,best,w,inverse,vertices*[-height,height,-height]


def bake(index):
    src=ROOT/"建模素材库/3D模型素材/rplayerx"/f"rplayer{index}_base.glb"
    raw=src.read_bytes()
    size=struct.unpack_from("<I",raw,12)[0]
    doc=json.loads(raw[20:20+size])
    buf=bytearray(raw[28+size:])
    def view(i):
        v=doc["bufferViews"][i]
        return v.get("byteOffset",0),v["byteLength"]
    def array(i,cols):
        a=doc["accessors"][i]
        offset=view(a["bufferView"])[0]+a.get("byteOffset",0)
        typ={5126:"<f4",5125:"<u4",5123:"<u2"}[a["componentType"]]
        return np.frombuffer(buf,typ,count=cols*a["count"],offset=offset).reshape(-1,cols)
    pr=doc["meshes"][0]["primitives"][0]
    attrs=pr["attributes"]
    pos=array(attrs["POSITION"],3)
    norm=array(attrs["NORMAL"],3)
    pts=pos[:,[0,2,1]].astype(float)
    pts[:,1]*=-1
    pts/=pts[:,1].max()
    triangles=array(pr["indices"],1).reshape(-1,3)
    xs=pts[triangles,0]-PROFILES[index-1][1]
    cut=(pts[triangles,1].max(1)<.22)&(xs.min(1)<0)&(xs.max(1)>=0)
    triangles[cut,:]=triangles[cut,0:1]
    nodes,joints,w,inv,v=bind(pts,triangles,index)
    pos[:]=v
    norm[:]=norm[:,[0,2,1]]*-1
    for name,values in [("POSITION",pos),("NORMAL",norm)]:
        doc["accessors"][attrs[name]].update(min=values.min(0).tolist(),max=values.max(0).tolist())
    # Repack embedded textures and skin, leaving the source GLB untouched.
    payload=bytearray()
    images={item["bufferView"]:item for item in doc["images"]}
    color_index=doc["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"]["index"]
    color_view=doc["images"][doc["textures"][color_index]["source"]]["bufferView"]
    for i,entry in enumerate(doc["bufferViews"]):
        start,length=view(i)
        data=buf[start:start+length]
        if i in images:
            image=Image.open(io.BytesIO(data)).convert("RGB")
            image.thumbnail((2048,2048) if i==color_view else (1024,1024),Image.Resampling.LANCZOS)
            stream=io.BytesIO()
            image.save(stream,"JPEG",quality=95,subsampling=0)
            data=stream.getvalue()
            images[i]["mimeType"]="image/jpeg"
        entry.update(byteOffset=len(payload),byteLength=len(data))
        payload.extend(data)
        payload.extend(bytes(-len(payload)%4))
    def append(data,typ,kind):
        doc["bufferViews"].append(dict(buffer=0,byteOffset=len(payload),byteLength=data.nbytes))
        payload.extend(data.tobytes())
        doc["accessors"].append(dict(bufferView=len(doc["bufferViews"])-1,componentType=typ,count=len(data),type=kind))
        return len(doc["accessors"])-1
    attrs["JOINTS_0"]=append(joints.astype("<u2"),5123,"VEC4")
    attrs["WEIGHTS_0"]=append(w.astype("<f4"),5126,"VEC4")
    doc["skins"]=[dict(joints=list(range(33)),skeleton=0,inverseBindMatrices=append(inv.astype("<f4"),5126,"MAT4"))]
    doc["nodes"]=nodes+[dict(mesh=0,skin=0,name="Uniform")]
    doc["scenes"]=[dict(nodes=[0,33])]
    doc["scene"]=0
    mat=doc["materials"][0]
    mat.pop("extensions",None)
    mat["pbrMetallicRoughness"].update(metallicFactor=.16,roughnessFactor=.92)
    doc["buffers"]=[dict(byteLength=len(payload))]
    header=json.dumps(doc,separators=(",",":")).encode()
    header+=b" "*(-len(header)%4)
    result=struct.pack("<4sIII4s",b"glTF",2,28+len(header)+len(payload),len(header),b"JSON")+header+struct.pack("<I4s",len(payload),b"BIN\0")+payload
    (OUTPUT/f"ranger_{index}.glb").write_bytes(result)
    print(index,len(pos),len(result))


if __name__=="__main__":
    OUTPUT.mkdir(parents=True,exist_ok=True)
    for i in range(1,6):
        bake(i)
