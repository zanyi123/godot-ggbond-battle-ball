extends SceneTree
# 独立规则测试，不写档。--headless -s res://scripts/test3d/regression/test_origin.gd
var failed := 0
var passed := 0

func check(ok: bool, msg: String):
	if ok:
		passed += 1
	else:
		printerr("FAIL ", msg)
		failed += 1

func _initialize():
	call_deferred("run")

func run():
	var rules = load("res://scripts/systems/origin/range.gd")
	if not rules:
		quit(1)
		return
	var field = rules.new()
	var data = root.get_node("DataManager")
	field.setup(data.elements, data.spirits, {}, -1)
	check(field.sites.size() == 24, "O1 栖息地")
	var counts := {}
	for s in field.sites:
		counts[s.key] = counts.get(s.key, 0) + 1
		check(field.walkable(s.at), "O2 上岸 " + s.id)
		check(s.species.begins_with("spirit_") and s.species != "spirit_1" and not "accept" in s.species, "O3 排除验收数据")
		if s.key == "冰雪":
			check(field.bank(s.at) < 1200, "O4 玄冰靠水")
	for key in data.elements.elements:
		check(counts.get(key, 0) == 2 * data.elements.element_encounter_rate[key], "O5 " + key)
	check(not field.walkable(Vector2(field.river(1000),1000)), "O6 深水")
	for z in field.BRIDGES:
		check(field.walkable(Vector2(field.river(z),z)), "O7 桥")
	check(not field.walkable(Vector2(30000,0)), "O8 边界")
	var site = field.sites[0]
	field.tick(0.1, site.at, true)
	check(field.target == site and site.hp < site.max_hp, "O9 手环")
	field.tick(0.1, site.at + Vector2(0,1400), true)
	check(field.target.is_empty() and site.hp == site.max_hp, "O10 脱战复位")
	for i in 110:
		field.tick(0.05, site.at, true)
	check(field.records.has(site.id) and field.records.size() == 1 and field.target.is_empty(), "O11 捕捉一次")
	var second = rules.new()
	second.setup(data.elements, data.spirits, field.records, -1)
	second.tick(0.1, site.at, true)
	check(second.target.is_empty(), "O12 重进不再战")
	for i in 480:
		second.tick(0.05, field.sites[16].at+Vector2(0,300), false)
	check(second.life == 0, "O13 反击败退")
	var all = rules.new()
	all.setup(data.elements,data.spirits,{},-1)
	for s in all.sites:
		for i in 160:
			all.tick(0.05,s.at,true)
		check(all.life>0 and all.records.get(s.id,"")==s.species,"O14 "+s.id)
		for i in 260:
			all.tick(0.05,rules.START,false)
	check(all.records.size()==24,"O15 全收集")
	var catalog = load("res://scripts/systems/spirit_system/origin_catalog.gd")
	var stats: Dictionary = catalog.counts(all.records)
	for entry in catalog.all():
		check(stats[entry.id]==entry.total and stats[entry.id]==counts[entry.key],"O30 元灵记录 "+entry.title)
		check(not data.get_skill_by_id(entry.skill.source).is_empty(),"O31 招式参照 "+entry.title)
	spawns(rules,data)
	for index in [0,6,12,16,20,22]:
		encounter(rules,data,index)
	print("ORIGIN RULES ",passed," passed / ",failed," failed")
	quit(int(failed > 0))

func spawns(rules, data):
	var a = rules.new()
	var b = rules.new()
	var samples := {}
	var total := {}
	for seed_value in range(1,101):
		a.setup(data.elements,data.spirits,{},seed_value)
		b.setup(data.elements,data.spirits,{},seed_value)
		for i in a.sites.size():
			var s: Dictionary = a.sites[i]
			if i == 0:
				check(s.present, "O16 入门青藤保底")
				continue
			samples[s.chance] = samples.get(s.chance,0)+int(s.present)
			total[s.chance] = total.get(s.chance,0)+1
			if s.present != b.sites[i].present:
				check(false,"O17 同种子重现")
	for chance in samples:
		var proportion: float = float(samples[chance])/total[chance]
		print("SPAWN ",chance," -> ",samples[chance],"/",total[chance])
		check(absf(proportion-chance)<0.065,"O18 概率分布")
	check(samples.size()==3,"O19 三档")
	var caught: Dictionary = {a.sites[0].id:a.sites[0].species}
	a.setup(data.elements,data.spirits,caught,314)
	var unseen := {}
	for s in a.sites:
		if not s.present and not caught.has(s.id):
			unseen[s.id] = s.wait_left
	for i in 600:
		a.tick(0.1,Vector2(30000,0),false)
	check(not unseen.is_empty(),"O20a 存在待出现点位")
	for s in a.sites:
		if unseen.has(s.id):
			check(not s.present and s.wait_left==unseen[s.id],"O20b 远处不累计 "+s.id)
	for s in a.sites:
		if not s.present and not caught.has(s.id):
			for i in 600:
				a.tick(0.1,s.at+Vector2(0,1850),false)
	for s in a.sites:
		check(s.present != caught.has(s.id), "O20 60秒保底及已捕获排除 "+s.id)

func encounter(rules, data, i: int):
	var field = rules.new()
	field.setup(data.elements,data.spirits,{},-1)
	var s: Dictionary = field.sites[i]
	var p: Vector2 = s.at+Vector2(0,400)
	var active: bool = s.key in ["金刚","雷火","梦幻"]
	field.tick(0.05,p,false)
	check(field.target.is_empty()!=active,"O21 主被动 "+s.title)
	if not active:
		for frame in 90:
			field.tick(0.05,p,false)
		check(field.life==100 and field.target.is_empty(),"O22 被动不先手 "+s.title)
	field.tick(0.05,p,true)
	var expected := p+Vector2(0,125) if s.key=="金刚" else p
	check(field.target==s and s.phase=="windup" and s.aim==expected,"O23 预警落点 "+s.title)
	var hp: float = s.hp
	field.tick(0.1,p,true)
	if s.key=="大地":
		check(hp-s.hp<2.0,"O24 缩壳减伤")
	for frame in 180:
		field.tick(0.02,p,false)
		if field.life<100:
			break
	check(field.life==100-s.skill.damage,"O25 站定命中 "+s.title)
	if s.key=="草木":
		check(field.move_scale==0 and not field.status.is_empty(),"O26 缠绕")
	if s.key=="冰雪":
		check(field.move_scale>0 and field.move_scale<1,"O27 减速")
	field.tick(0.1,s.at+Vector2(1300,0),false)
	check(field.target.is_empty() and field.move_scale==1 and field.charge==0 and s.hp==s.max_hp,"O28 逃离 "+s.title)
	field.setup(data.elements,data.spirits,{},-1)
	s = field.sites[i]
	field.tick(0.05,p,true)
	var lock: Vector2 = s.aim
	var phases := {}
	for frame in 180:
		field.tick(0.02,p+Vector2(390,0),false)
		phases[s.phase] = true
		if s.phase=="recover":
			break
	check(s.aim==lock and phases.has("attack") and phases.has("recover") and field.life==100,"O29 横移躲避 "+s.title)
	field.setup(data.elements,data.spirits,{},-1)
	s = field.sites[i]
	field.tick(0.05,p,true)
	var hits := 0
	for frame in 180:
		var before: float = field.life
		var old_hp: float = s.hp
		var blink: bool = s.key=="梦幻" and s.phase=="attack"
		field.tick(0.02,p,blink)
		if blink and s.hp!=old_hp:
			check(false, "O32 闪袭化雾期间免疫")
		if before>field.life:
			hits += 1
	check(hits==1,"O33 首轮仅命中一次 "+s.title)
	if s.key=="金刚" or s.key=="雷火":
		field.setup(data.elements,data.spirits,{},-1)
		s = field.sites[i]
		field.block(s.at+Vector2(0,165),65)
		field.tick(0.05,p,false)
		check(field.walkable(s.aim) and s.aim.distance_to(s.at)<110,"O34 撞墙终止 "+s.title)
