shader_type spatial;
render_mode cull_disabled;
varying vec2 ground;
void vertex(){ ground=VERTEX.xz; }
float grain(vec2 p){
	vec3 q=fract(p.xyx*vec3(.1031,.1030,.0973));
	q+=dot(q,q.yzx+33.33);
	return fract((q.x+q.y)*q.z);
}
// 两个最近胞元间的距离差形成不规则冷却壳和冰裂纹。
float seam(vec2 p){
	vec2 best=vec2(9.0);
	for(int i=-1;i<=1;i++){
		for(int j=-1;j<=1;j++){
			vec2 v=vec2(float(i),float(j));
			vec2 k=floor(p)+v;
			vec2 d=v+.18+.64*vec2(grain(k),grain(k+17.0))-fract(p);
			float r=dot(d,d);
			best=vec2(min(best.x,r),min(best.y,max(best.x,r)));
		}
	}
	return best.y-best.x;
}
void fragment(){
	float r=length(UV)+.075*sin(UV.x*6.+UV.y*3.)*cos(UV.y*5.-UV.x*2.);
	if(r>1.){ discard; }
	int kind=int(UV2.x+.5);
	float lip=smoothstep(.82,1.,r);
	float n=grain(floor(ground*.23));
	float wave=sin(ground.x*.09+sin(ground.y*.061)+TIME*.8);
	vec3 c=vec3(0.);
	vec3 glow=vec3(0.);
	float rough=.85;
	if(kind<2){
		float crust=seam(ground*.022+vec2(TIME*.105,.065*wave));
		float heat=1.-smoothstep(.025,.32,crust+lip*.3);
		if(kind==1){heat*=.42;}
		c=mix(vec3(.083,.021,.026),vec3(.95,.13,.009),heat);
		glow=vec3(1.,.14+.39*heat,.01)*heat*(1.7+.37*wave);
	}else if(kind==2){
		float crack=1.-smoothstep(.006,.048,seam(ground*.014));
		c=mix(vec3(.035,.47,.71),vec3(.72,.97,1.),clamp(lip+.76*crack+.075*wave,0.,1.));
		glow=vec3(.16,.63,.78)*crack*.48;
		rough=.16;
	}else if(kind==3){
		float fold=sin(ground.y*.065+sin(ground.x*.035));
		c=mix(vec3(.49,.72,.95),vec3(1.),.59+.23*fold-.31*lip+.12*n);
	}else if(kind==4){
		float ripples=sin(length(UV+vec2(.17,.1))*53.-TIME*2.);
		c=mix(vec3(.095,.037,.019),vec3(.36,.15,.06),lip+.11*n+.1*wave);
		c+=.07*smoothstep(.93,1.,ripples)*(1.-lip);
		rough=.26+.6*lip;
	}else if(kind==5){
		c=mix(vec3(.027,.19,.066),vec3(.41,.71,.062),.26+.3*n+.25*wave+.18*lip);
	}else if(kind==6){
		float flux=abs(sin(length(UV)*13.+UV.x*UV.y*5.-TIME*1.8));
		c=mix(vec3(.067,.095,.138),vec3(.39,.32,.14),n*.55+lip*.45);
		glow=vec3(1.,.53,.056)*(1.-smoothstep(.03,.2,flux))*.9;
		rough=.34;
	}else{
		float swirl=sin(atan(UV.y,UV.x)*4.+r*18.+TIME*2.4);
		c=vec3(.037,.008,.087);
		glow=mix(vec3(.34,.035,.8),vec3(.22,.73,1.),lip)*(smoothstep(.48,1.,swirl)*r+.45*lip);
	}
	ALBEDO=c;
	EMISSION=glow;
	ROUGHNESS=rough;
}
