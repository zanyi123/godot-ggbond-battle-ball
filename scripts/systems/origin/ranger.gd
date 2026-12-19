extends Node3D
## 统一使用新版造型。按各自骨段的静置方向解算动作，保留原始 T/A 姿差异。
const F = preload("forms.gd")
const NAMES := ["林源","石岳","伊斯克拉","霜见","清鸢"]
const COLORS := ["ffd165","ffa462","ff592f","8de9ff","9bfe99"]
const HEIGHTS := [151,165,149,147,136]
var rig: Skeleton3D
var wrist: Node3D
var phase := 0.0
var clock := 0.0
var slots := []
var number: int
var speed := 0.0
var focus := 0.0
var recoil := 0.0
var travel := 0.0
var action := ""
var fall := 0.0
var relative_yaw := 0.0
## 外部传入水陆混合权重，满值时水面在根节点以上身高的 70%。
var swim: float = 0.0
# 地面在角色局部 X、Z 轴上的高差斜率。预览模型与平台上默认水平。
var slope := Vector2.ZERO
var stroke := 0.0
var water := 0.0
var body_pitch := 0.0
var landing := 0.0
var last_action := ""
var gait_yaw := 0.0
var landing_strength := 0.0
var lean := 0.0
# 宽袖、披风与裙摆需更大的侧向净空，按五人静置臂展分别补偿。
const ARM_SPACE := [0.13,0.15,0.16,0.31,0.24]
var tilt := 0.0
var grip := Vector3.ZERO
var indices := {}
var offsets := {}

func _init(index:=1):
	number = clampi(index,1,5)
	var model: Node3D = load("res://assets/origin/ranger_%d.scn"%number).instantiate()
	add_child(model)
	rig = model.find_children("*","Skeleton3D",true,false)[0]
	for i in rig.get_bone_count():
		var id := rig.get_bone_name(i)
		indices[id] = i
		offsets[id] = rig.get_bone_rest(i).origin
	var band := BoneAttachment3D.new()
	rig.add_child(band)
	band.bone_idx = indices.LeftHand
	var axis: Vector3 = offsets.LeftHand.normalized()
	var ring := F.pivot(band,-axis*2.4)
	ring.quaternion = Quaternion(Vector3.UP,axis)
	var r: float = [3.8,5.1,3.4,4.8,3.3][number-1]
	if number!=3:
		F.part(ring,"tube",Vector3.ZERO,Vector3(r,3.1,r),"222e47")
		for s in [-1,1]:
			F.part(ring,"tube",Vector3.UP*s*2.7,Vector3(r+0.3,0.4,r+0.3),"bf9956")
		for i in 6:
			var a := i*TAU/6
			slots.append(F.part(ring,"box",Vector3(cos(a),0,-sin(a))*r,Vector3(0.46,1.96,0.75),"ffbf51",Vector3(0,i*60,0),0.5))
	else:
		# 终身能力者由手臂刻印发射，不戴恒源手环。
		for i in 4:
			slots.append(F.part(ring,"gem",Vector3(0,-1.5*i,r),Vector3(0.8,2,0.75),"ff8929",Vector3(0,0,36),1.1))
	wrist = F.pivot(ring,Vector3(0,1,r+0.5))
	pose(0,0,false,Color.WHITE)

func emitter() -> Vector3:
	# 骨骼挂件在渲染前刷新，物理步的激光直接用本步手骨姿态。
	var local: Vector3 = wrist.get_parent().transform*wrist.position
	return rig.to_global(rig.get_bone_global_pose(indices.LeftHand)*local)

func _rot(id: String, q: Quaternion):
	rig.set_bone_pose_rotation(indices[id],q.normalized())

func _x(a: float) -> Quaternion:
	return Quaternion(Vector3.RIGHT,a)

func _z(a: float) -> Quaternion:
	return Quaternion(Vector3.BACK,a)

func _y(a: float) -> Quaternion:
	return Quaternion(Vector3.UP,a)

func pose(dt: float, velocity: float, aiming: bool, tint: Color):
	clock += dt
	if last_action!="" and action=="":
		landing = 1.0
		landing_strength = 1.0 if last_action=="drop" else 0.58
	last_action = action
	landing = maxf(0.0,landing-dt*3.8)
	var absorb := sin(landing*PI)*landing*landing_strength
	var slump := smoothstep(0,0.94,fall)
	water = clampf(swim,0,1)*(1-slump) if action.is_empty() else 0.0
	var last_speed := speed
	speed = lerpf(speed,clampf(velocity,0,1),1-exp(-dt*13))
	lean = lerpf(lean,clampf((speed-last_speed)/maxf(dt,0.001),-3,3),1-exp(-dt*8))
	focus = lerpf(focus,float(aiming and action.is_empty()),1-exp(-dt*15))
	gait_yaw = lerp_angle(gait_yaw,relative_yaw,1-exp(-dt*14))
	recoil = maxf(0,recoil-dt*3.6)
	var stride := smoothstep(0.0,0.29,speed)*(1-water)*(1-slump)
	var run := smoothstep(0.41,0.92,speed)*(1-water)
	var step_rate := lerpf(1.32,2.17,run)*sqrt(151.0/HEIGHTS[number-1])
	phase = fmod(phase+TAU*dt*step_rate*stride,TAU)
	stroke = fmod(stroke+dt*TAU*(0.48+speed*0.81)*water,TAU)
	var breath := sin(clock*2.75)
	var lift := sin(travel*PI) if action!="" else 0.0
	var climbing := action=="climb"
	var bend := -0.035-0.18*run+0.018*breath-0.14*focus-0.45*lift+0.14*recoil-0.8*slump-0.035*lean-0.20*absorb
	bend = lerpf(bend,0.12,water)
	var twist := 0.12*cos(phase)*stride-0.15*focus+0.09*water*sin(stroke)
	var turn := sin(gait_yaw)*0.48*focus*(1-water)
	var hips: Vector3 = offsets.Hips
	var bounce := 1.2+stride*(3.2+1.6*run+(2.1+run)*cos(phase*2-0.8))
	hips.y -= bounce+focus*2.1+slump*hips.y*0.72+lift*5.0+absorb*11.0
	hips.x += 1.6*stride*sin(phase)
	# 踩水与前游保持颈部高度一致，俯身幅度变化时反算骨盆高度。
	body_pitch = -water*(0.36+0.74*smoothstep(0,0.36,speed)*(1-0.6*focus))
	var neck_span: float = offsets.Spine.y+offsets.Spine1.y+offsets.Spine2.y+offsets.Neck.y+offsets.Head.y
	var float_y: float = 0.76*HEIGHTS[number-1]-neck_span*cos(body_pitch+0.08)+1.5*cos(stroke*2)
	hips.y = lerpf(hips.y,float_y,water)
	rig.set_bone_pose_position(indices.Hips,hips)
	_rot("Hips",_y(turn)*_x(body_pitch))
	_rot("Spine",_x(bend*0.46)*_y(twist*0.5-turn*0.5))
	_rot("Spine1",_x(bend*0.36)*_y(twist*0.5-turn*0.5))
	_rot("Spine2",_x(bend*0.18)*_z(0.025*breath+0.04*stride*sin(phase)))
	_rot("Neck",_x(-bend*0.36-body_pitch*0.42))
	_rot("Head",_x(-bend*0.58-body_pitch*0.52+tilt*focus*0.5-0.37*slump)*_y(-twist*0.9+sin(clock*1.6)*0.08*(1-stride)*(1-focus)))
	for side in ["Left","Right"]:
		var sign_x := -1.0 if side=="Left" else 1.0
		var cycle := fmod(phase/TAU+(0.5 if side=="Left" else 0.0),1.0)
		var wave := cos(cycle*TAU-0.24)
		_leg(side,cycle,stride,run,lift,climbing,slump,hips.y,sign_x)
		var pitch := -wave*stride*(0.41+run*0.43)-0.21-0.38*run+0.04*sin(clock*2.7)
		var flex := 0.22+stride*(0.32-0.13*sin(cycle*TAU))+run*0.63
		var spread: float = ARM_SPACE[number-1]+0.07*run
		var pull_phase := stroke+PI if side=="Left" else stroke
		var paddle := smoothstep(0,0.36,speed)
		pitch = lerpf(pitch,0.45-body_pitch+cos(pull_phase)*(0.36+0.72*paddle),water)
		flex = lerpf(flex,0.68+0.46*sin(pull_phase),water)
		spread += water*(0.48-0.32*sin(pull_phase))
		if side=="Left":
			pitch = lerpf(pitch,1.39-bend-body_pitch+tilt+0.07*recoil,focus)
			flex = lerpf(flex,0.23+0.22*recoil,focus)
			spread = lerpf(spread,0.09,focus)
		else:
			pitch = lerpf(pitch,0.12,focus)
			flex = lerpf(flex,1.36,focus)
			spread += focus*0.26
		if action!="":
			var reach := smoothstep(0,0.21,travel)*(1-smoothstep(0.70,1,travel))
			if climbing:
				var pull := smoothstep(0.28,0.75,travel)
				pitch = lerpf(pitch,lerpf(2.34,0.35,pull)+sign_x*0.13,reach)
				flex = lerpf(flex,0.28+0.6*lift,reach)
				spread += 0.14*lift
			elif action=="drop":
				pitch = lerpf(pitch,0.28-0.56*sin(PI*travel),reach)
				spread += 0.94*lift
				flex = lerpf(flex,0.41,reach)
			else:
				var plant := 1.0-smoothstep(0.18,0.61,travel)
				pitch = lerpf(pitch,(-0.94+plant*1.97) if sign_x<0 else (1.12-1.35*plant),reach)
				flex = lerpf(flex,0.24+0.32*lift,reach)
				spread += 0.54*lift
		pitch = lerpf(pitch,1.72,slump)
		_arm(side,pitch,flex,sign_x*spread)
		if climbing:
			_grip_ledge(side,sign_x)
	for slot in slots:
		slot.material_override = F.paint(tint if aiming else Color(COLORS[number-1]),1.7 if aiming else 0.6)

func _arm(side: String, pitch: float, flex: float, spread: float):
	var a: Vector3 = offsets[side+"ForeArm"]
	var b: Vector3 = offsets[side+"Hand"]
	# 先外展再屈肩，避免手抬过肩后向内翻入脸部或披风。
	var upper := _x(pitch)*_z(spread)*Quaternion(a.normalized(),Vector3.DOWN)
	var lower := _x(pitch+flex)*_z(spread*0.68)*Quaternion(b.normalized(),Vector3.DOWN)
	_rot(side+"Arm",upper)
	_rot(side+"ForeArm",upper.inverse()*lower)
	_rot(side+"Hand",_x(0.01))

func _grip_ledge(side: String, s: float):
	# Two-bone reach in shoulder space. Relax the grip as the chest clears the lip.
	var contact := smoothstep(0.08,0.22,travel)*(1-smoothstep(0.41,0.59,travel))
	if contact<=0.0:
		return
	var parent := rig.get_bone_global_pose(indices[side+"Shoulder"])
	var goal: Vector3 = parent.affine_inverse()*(grip+Vector3(s*18,2,0))-offsets[side+"Arm"]
	var upper: Vector3 = offsets[side+"ForeArm"]
	var lower: Vector3 = offsets[side+"Hand"]
	var a := upper.length()
	var b := lower.length()
	var dist := clampf(goal.length(),absf(a-b)+0.01,a+b-0.02)
	var axis := goal.normalized()
	var pole := Vector3(s*0.58,-1,0.33).slide(axis).normalized()
	var proj := (a*a+dist*dist-b*b)/(2*dist)
	var elbow := axis*proj+pole*sqrt(maxf(0,a*a-proj*proj))
	var arm_q := Quaternion(upper.normalized(),elbow.normalized())
	var fore_q := arm_q.inverse()*Quaternion(lower.normalized(),(axis*dist-elbow).normalized())
	var i: int = indices[side+"Arm"]
	var j: int = indices[side+"ForeArm"]
	rig.set_bone_pose_rotation(i,rig.get_bone_pose_rotation(i).slerp(arm_q,contact))
	rig.set_bone_pose_rotation(j,rig.get_bone_pose_rotation(j).slerp(fore_q,contact))

func _leg(side: String, cycle: float, stride: float, run: float, lift: float, climb: bool, slump: float, hip_y: float, sign_x: float):
	var thigh: Vector3 = offsets[side+"Leg"]
	var calf: Vector3 = offsets[side+"Foot"]
	var a := thigh.length()
	var b := calf.length()
	var support := lerpf(0.52,0.31,run)
	var swing := clampf((cycle-support)/(1-support),0,1)
	var step := (1-2*cycle/support) if cycle<support else (-cos(PI*swing))
	var rate := lerpf(1.32,2.17,run)*sqrt(151.0/HEIGHTS[number-1])
	var reach := minf(speed*520.0*support/(2*rate),(a+b)*0.53)*stride*step
	var travel_dir := gait_yaw*focus
	var side_reach := sin(travel_dir)*reach
	reach *= cos(travel_dir)
	var raise := (9+16*run)*stride*pow(sin(PI*swing),2)
	var foot_x: float = offsets[side+"UpLeg"].x+sign_x*3.0-side_reach
	var ground := slope.dot(Vector2(foot_x,-reach))*(1-water)*(1-lift)
	var v: float = hip_y-0.065*HEIGHTS[number-1]-raise-clampf(ground,-10,15)
	var d := clampf(Vector3(v,reach,side_reach).length(),absf(a-b)+0.01,a+b-0.02)
	var angle := atan2(reach,v)
	var knee := acos(clampf((d*d-a*a-b*b)/(2*a*b),-1,1))
	var upper := angle+acos(clampf((a*a+d*d-b*b)/(2*a*d),-1,1))
	var tuck := 1.18+sign_x*0.23
	var fold := 1.73+sign_x*0.18
	if climb:
		# 贴壁时小腿后收，脚抬到台面后再交替迈膝。
		var plant := smoothstep(0.52+sign_x*0.05,0.76+sign_x*0.05,travel)
		tuck = lerpf(0.24,1.18,plant)
		fold = lerpf(0.94,1.53,plant)
	elif action=="drop":
		tuck = 0.48+sign_x*0.21
		fold = 0.87-sign_x*0.26
	upper = lerpf(upper,tuck,lift)
	knee = lerpf(knee,fold,lift)
	var kick := sin(stroke*2)*sign_x
	upper = lerpf(upper,0.18+kick*0.31,water)
	knee = lerpf(knee,0.48+0.29*cos(stroke*2)*sign_x,water)
	knee = lerpf(knee,1.93,slump)
	upper = lerpf(upper,0.48,slump)
	var spread := (0.042+0.12*focus+lift*0.15)*sign_x-atan2(side_reach,v)
	# Bend in the sagittal plane while preserving the lateral spacing of each boot.
	var high := _z(spread)*_x(upper-atan2(-thigh.z,-thigh.y))
	var low := _z(spread)*_x(upper-knee-atan2(-calf.z,-calf.y))
	_rot(side+"UpLeg",high)
	_rot(side+"Leg",high.inverse()*low)
	var heel := stride*(0.13+0.07*run)*(1-smoothstep(0,0.11,cycle)+smoothstep(0.85,1,cycle))
	var toe_off := stride*smoothstep(support-0.11,support,cycle)*(1-smoothstep(0,0.34,swing))
	var foot_pitch := heel-0.31*toe_off-0.51*raise/32.0-0.43*lift-0.92*slump-0.89*water
	var contact := (1-water)*(1-lift)*(1-smoothstep(0,8,raise))
	_rot(side+"Foot",low.inverse()*_z(atan(slope.x)*contact)*_x(foot_pitch-atan(slope.y)*contact))
