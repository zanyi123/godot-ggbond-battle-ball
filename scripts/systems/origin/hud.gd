extends Control
## 源地 2D 仪表，仅绘制场景与规则层快照。
const Field = preload("range.gd")
const INK := Color("0b1c2df0")
const MILK := Color("fff9e9")
const MINT := Color("8bffce")
const GOLD := Color("ffdb84")
var game
var field: Field
var atlas: ImageTexture
var font := ThemeDB.fallback_font
var map_center := Vector2(556,450)
const SCALE := 0.024

func bind(scene):
	game = scene
	field = scene.rules
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var img := Image.create(432,360,false,Image.FORMAT_RGB8)
	for y in 360:
		for x in 432:
			var p := (Vector2(x,y)-Vector2(216,180))/0.012
			var c: Color = game.land.ground[game.land.region(p)].lerp(Color("243e4c"),0.59)
			c = c.lightened(game.land.height(p)*0.00032)
			if game.land.path(p)<132:
				c = c.lightened(0.24)
			if field.bank(p)<0:
				c = Color("2c95b2")
			if field.bridge(p):
				c = GOLD
			if field.edge(p)<250:
				c = Color("1a2d40")
			img.set_pixel(x,y,c)
	atlas = ImageTexture.create_from_image(img)

func _process(_dt):
	queue_redraw()

func label(p: Vector2, text: String, sz:=20, c:=MILK, center:=false):
	if center:
		p.x -= font.get_string_size(text,HORIZONTAL_ALIGNMENT_LEFT,-1,sz).x/2
	draw_string_outline(font,p,text,HORIZONTAL_ALIGNMENT_LEFT,-1,sz,4,Color("0b1b2eba"))
	draw_string(font,p,text,HORIZONTAL_ALIGNMENT_LEFT,-1,sz,c)

func plate(p: Vector2,w: float,h: float,c:=INK):
	draw_colored_polygon(PackedVector2Array([p,p+Vector2(w,0),p+Vector2(w-13,h),p+Vector2(0,h)]),c)

func meter(p: Vector2,w: float,f: float,c: Color):
	draw_rect(Rect2(p,Vector2(w,9)),Color("344457"))
	draw_rect(Rect2(p,Vector2(w*clampf(f,0,1),9)),c)

func pin(p: Vector2, s: Dictionary, r: float):
	var caught := field.records.has(s.id)
	draw_circle(p,r+2.0,INK)
	draw_circle(p,r,s.color if caught or s.present else Color("586777"),s.present,2 if not s.present else -1,true)
	if caught:
		draw_polyline(PackedVector2Array([p+Vector2(-4,0),p+Vector2(-1,3),p+Vector2(4,-4)]),MILK,1.6,true)
	if game.waypoint == s:
		draw_arc(p,r+6,0,TAU,32,MILK,2,true)

func pointer(p: Vector2):
	var a := Vector2.UP.rotated(-game.yaw)
	draw_circle(p,12,INK)
	draw_colored_polygon(PackedVector2Array([p+13*a,p+10*a.rotated(2.45),p+4*-a,p+10*a.rotated(-2.45)]),MILK)

func draw_radar():
	var p := Vector2(1287,137)
	draw_circle(p,107,INK)
	draw_arc(p,102,0,TAU,96,Color("70adad"),1.5,true)
	var k := 0.013
	var offset: Vector2 = game.pos
	for j in range(-95,96,3):
		var z := offset.y+j/k
		var line := sqrt(96*96-j*j)
		var origin := Vector2(216,180)+(offset+Vector2(-line,j)/k)*0.012
		draw_texture_rect_region(atlas,Rect2(p+Vector2(-line,j-1.5),Vector2(2*line,3)),Rect2(origin,Vector2(2*line*0.012/k,3)),Color(0.84,0.94,1,0.85))
		var x := (field.river(z)-offset.x)*k
		var half := field.width(z)*k
		var reach := sqrt(96*96-j*j)
		if absf(x)-half < reach:
			draw_line(p+Vector2(maxf(x-half,-reach),j),p+Vector2(minf(x+half,reach),j),Color("2a849d"),3.2)
	for z in Field.BRIDGES:
		var bridge := (Vector2(field.river(z),z)-offset)*k
		if bridge.length()<90:
			draw_line(p+bridge-Vector2(14,0),p+bridge+Vector2(14,0),GOLD,3)
	for s in field.sites:
		var delta: Vector2 = (s.pos-offset)*k
		if delta.length() < 93 or game.waypoint == s:
			pin(p+delta.limit_length(91),s,6)
	pointer(p)
	label(p+Vector2(0,-91),"N",15,MILK,true)
	label(p+Vector2(0,132),"M   地图  /  图鉴",19,MILK,true)
	if not game.waypoint.is_empty():
		var site: Dictionary = game.waypoint
		label(p+Vector2(0,164),"◇  %s   %d 步" % [site.title,ceili(game.pos.distance_to(site.at)/80)],19,site.color,true)

func full_map():
	draw_rect(Rect2(0,0,1440,900),Color("091625"))
	label(Vector2(124,75),"源 地    /    探索地图",32)
	label(Vector2(1040,75),"源兽图鉴     %02d / %02d" % [field.records.size(),field.sites.size()],26,MINT)
	draw_texture_rect(atlas,Rect2(124,90,864,720),false)
	for s in field.sites:
		var p: Vector2 = map_center+s.at*SCALE
		pin(p,s,10)
		label(p+Vector2(0,34),s.title,16,s.color,true)
	pointer(map_center+game.pos*SCALE)
	for i in Field.TYPES.size():
		var key: String = Field.TYPES.keys()[i]
		var data: Array = Field.TYPES[key]
		var count := 0
		var total := 0
		var rarity := ""
		for s in field.sites:
			if s.key == key:
				total += 1
				count += int(field.records.has(s.id))
				rarity = s.rarity+"  "+str(roundi(s.chance*100))+"%"
		var p := Vector2(1040,119+i*115)
		draw_line(p,p+Vector2(304,0),Color("354458"),1)
		label(p+Vector2(0,37),data[0]+"  ·  "+data[1],25,data[3])
		label(p+Vector2(247,37),"%d / %d" % [count,total],19)
		label(p+Vector2(0,76),data[2]+"    "+rarity,19,Color("b6cad8"))
	label(Vector2(124,858),"点击追踪    实心 已出现    灰圈 待出现    对勾 已捕捉    金线 桥",20)
	label(Vector2(1040,858),"M  /  Esc    继续探索",20,GOLD)

func site_at(screen: Vector2) -> Dictionary:
	var p := screen*Vector2(1440,900)/size
	for s in field.sites:
		if p.distance_to(map_center+s.at*SCALE) <= 27:
			return s
	return {}

func _draw():
	if not atlas or game.roster.visible:
		return
	draw_set_transform(Vector2.ZERO,0,size/Vector2(1440,900))
	if game.map_open:
		full_map()
		return
	var nearby := field.nearest(game.pos)
	var target := field.target
	var area: String = Field.TYPES[game.land.region(game.pos)][2]
	if game.pos.distance_to(nearby.at)<1200:
		area = nearby.zone
	plate(Vector2(44,42),322,91)
	draw_rect(Rect2(44,42,5,91),MINT)
	label(Vector2(68,81),"源地   /   "+area,26)
	label(Vector2(68,113),"已捕捉   %02d  /  %02d" % [field.records.size(),field.sites.size()],18,MINT)
	draw_radar()
	label(Vector2(55,163),"中键换视角   /   "+game.view.LABELS[game.view.mode],17,MILK)
	if game.view.mode==2:
		for v in [Vector2.UP,Vector2.RIGHT,Vector2.DOWN,Vector2.LEFT]:
			draw_line(Vector2(720,450)+v*5,Vector2(720,450)+v*12,MINT if field.firing else MILK,2,true)
	if not game.travel.kind.is_empty():
		var danger: bool = game.travel.DPS.has(game.travel.kind)
		plate(Vector2(44,678),250,48)
		label(Vector2(65,710),game.travel.HINT[game.travel.kind],20,Color("ff9966") if danger else MINT)
	plate(Vector2(44,739),330,86)
	var user_id: int = game.hero.number
	var title: String = game.hero.NAMES[user_id-1]
	label(Vector2(66,776),title+"   /   "+("雷火刻印" if user_id==3 else "恒源手环"),20)
	label(Vector2(290,776),"%d" % ceili(field.life),24,MINT)
	meter(Vector2(66,793),270,field.life/100,MINT)
	if not target.is_empty():
		plate(Vector2(503,39),434,111)
		label(Vector2(720,73),"%s  ·  %s     %s" % [target.element,target.title,target.rarity],24,target.color,true)
		meter(Vector2(529,90),372,target.hp/target.max_hp,target.color)
		var d: float = game.pos.distance_to(target.pos)
		var text: String = target.skill.name+"   /   "
		match target.phase:
			"windup":
				var hint: String = {"草木":"避开藤鞭","大地":"避震与滚石","冰雪":"穿过冰刺间隙","雷火":"避开火径","金刚":"绕到侧翼","梦幻":"远离裂隙"}.get(target.key,"离开标记")
				text += "%.1f 秒  ·  %s" % [(1-field.charge)*target.skill.windup,hint]
			"attack":
				text += "释放中"
			"recover":
				text += "恢复中"
			_:
				text += "准备出击"
		if d>Field.REACH:
			text = "超出激光射程   /   离开光圈可脱战"
		if field.status!="":
			label(Vector2(720,192),"%s   %.1f 秒" % [field.status,field.status_left],23,GOLD,true)
		label(Vector2(720,131),text,18,GOLD,true)
		if not game.rules.firing and d<=Field.REACH:
			label(Vector2(720,765),"按住左键释放激光   /   离开光圈脱战",22,MILK,true)
	elif game.delay>0:
		plate(Vector2(530,64),380,65)
		label(Vector2(720,107),game.message,25,GOLD,true)
	elif game.pos.distance_to(nearby.at)<1400 and not field.records.has(nearby.id):
		var info: String
		if nearby.present:
			info = nearby.title+("  ·  主动攻击   靠近接战" if nearby.aggressive else "  ·  被动防御   按住左键发起捕捉")
		else:
			info = "%s  ·  暂未出现   %.0f 秒后重试" % [nearby.title,ceilf(nearby.wait_left)]
		label(Vector2(720,753),info,21,MILK,true)
	if game.traversal.prompt!="" and field.move_scale>=1:
		plate(Vector2(597,643),246,49)
		label(Vector2(715,676),game.traversal.prompt,22,GOLD,true)
	if field.impact>0:
		draw_rect(Rect2(0,0,1440,900),Color(1,0.13,0.07,field.impact*0.8),false,36)
	if field.life<=0:
		draw_rect(Rect2(0,0,1440,900),Color("191430bf"))
		label(Vector2(720,451),"源能耗尽   ·   返回大厅",38,MILK,true)
	plate(Vector2(44,842),1320,40,Color("0b1c2dd6"))
	label(Vector2(65,870),"WASD  移动     Shift  奔跑     右键拖动  转向     滚轮  远近     左键 / 空格  激光     E  攀爬 / 翻越     V  换人     M  地图     Esc  返回大厅",18)
