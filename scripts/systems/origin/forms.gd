extends RefCounted
## 共享几何原型，使用半径作为尺寸。角色按关节组合，植被走 MultiMesh。
static var shapes := {}
static var paints := {}

static func mesh(kind: String) -> Mesh:
	if shapes.has(kind):
		return shapes[kind]
	var m: Mesh
	match kind:
		"sphere","leaf","stone":
			m = SphereMesh.new()
			m.radius = 1
			m.height = 2
			m.radial_segments = 20 if kind=="sphere" else 9
			m.rings = 10 if kind=="sphere" else 5
		"ring":
			m = TorusMesh.new()
			m.inner_radius = 0.86
			m.outer_radius = 1.0
			m.rings = 40
			m.ring_segments = 6
		"box":
			m = BoxMesh.new()
			m.size = Vector3.ONE*2
		_:
			m = CylinderMesh.new()
			m.radial_segments = 6 if kind=="gem" else 14
			m.top_radius = {"tip":0.025,"gem":0.06,"tube":1.0,"coat":1.28}.get(kind,0.64)
			m.bottom_radius = 1
			m.height = 2
	shapes[kind] = m
	return m

static func paint(color: Color, shine:=0.0) -> StandardMaterial3D:
	var key := color.to_html()+str(shine)
	if paints.has(key):
		return paints[key]
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.78
	if shine > 0:
		mat.emission_enabled = true
		mat.emission = color
		mat.emission_energy_multiplier = shine
	if color.a < 1:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS
	paints[key] = mat
	return mat

static func part(parent: Node3D, kind: String, pos: Vector3, size: Vector3, tint, rot:=Vector3.ZERO, glow:=0.0) -> MeshInstance3D:
	var n := MeshInstance3D.new()
	n.mesh = mesh(kind)
	n.material_override = paint(Color(tint),glow)
	n.position = pos
	n.rotation_degrees = rot
	n.scale = size
	parent.add_child(n)
	return n

static func span(n: Node3D, a: Vector3, b: Vector3, radius: float):
	var axis := b-a
	if axis.length_squared() < 0.01:
		return
	n.transform = Transform3D(Basis(Quaternion(Vector3.UP,axis.normalized())).scaled_local(Vector3(radius,axis.length()/2,radius)),(a+b)/2)

static func rod(parent: Node3D, a: Vector3, b: Vector3, radius: float, tint, kind:="tube", glow:=0.0) -> MeshInstance3D:
	var n := part(parent,kind,a,Vector3.ONE,tint,Vector3.ZERO,glow)
	span(n,a,b,radius)
	return n

static func pivot(parent: Node3D, pos:=Vector3.ZERO) -> Node3D:
	var n := Node3D.new()
	parent.add_child(n)
	n.position = pos
	return n
