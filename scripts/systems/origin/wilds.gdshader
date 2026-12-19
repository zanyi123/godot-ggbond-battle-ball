shader_type spatial;
render_mode diffuse_burley, specular_disabled;
uniform int surface_type = 0;
varying vec3 world;
varying vec3 local;
varying vec3 base;
float hash(vec2 p){
	vec3 p3 = fract(vec3(p.xyx) * .1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x+p3.y)*p3.z);
}
float noise(vec2 p){
	vec2 f=fract(p),i=floor(p);
	f=f*f*(3.0-2.0*f);
	return mix(mix(hash(i),hash(i+vec2(1,0)),f.x),mix(hash(i+vec2(0,1)),hash(i+vec2(1)),f.x),f.y);
}
void vertex(){
	world = (MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	local = VERTEX;
	base = pow(max(COLOR.rgb,vec3(0.001)),vec3(2.2));
	if(surface_type==1){
		VERTEX.xz *= 1.0+0.07*sin(VERTEX.y*9.0+world.x*.05);
		VERTEX.x += .034*sin(TIME*1.15+world.z*.018)*max(VERTEX.y,0.);
	}
	if(surface_type==3){
		VERTEX.x += .16*sin(TIME*2.6+world.z*.024+world.x*.016)*max(VERTEX.y,0.);
	}
}
void fragment(){
	vec3 c=base;
	vec2 p=world.xz+world.y*vec2(.36,.72);
	if(surface_type==0){
		float patches=noise(p*.014)*.53+noise(p*.035)*.32+noise(p*.15)*.15;
		c*=.73+.43*patches+.14*smoothstep(.58,.60,patches);
		c+=vec3(.042,.026,.006)*smoothstep(.75,.78,noise(p*.085));
	}else if(surface_type==1){
		float leaves=noise(p*.026)*.48+noise(p*.074)*.36+noise(p*.16)*.16;
		float mask=smoothstep(.53,.55,leaves);
		c*=.72+.40*local.y+.15*leaves+.32*mask;
		c+=vec3(.08,.086,.008)*smoothstep(.64,.67,leaves);
	}else if(surface_type==2){
		vec2 bark=vec2(atan(local.z,local.x)*9.0,local.y*2.2);
		float grain=noise(bark+.45*noise(bark*.55));
		c*=.73+grain*.62-.29*smoothstep(.69,.73,grain);
	}else if(surface_type==4){
		float h=local.y;
		float u=atan(local.z,local.x+.0001);
		float basalt=noise(world.xz*.012+world.y*.007);
		float bend=.46*sin(11.*h+4.*u)+.62*sin(h*4.-u*5.);
		float vein=abs(sin(5.*u+bend+.28*basalt));
		float flow=noise(vec2(vein*4.,h*9.+TIME*.95));
		float heat=(1.-smoothstep(.05,.24+.24*flow,vein))*smoothstep(-.94,-.34,h);
		heat=max(heat,smoothstep(.95,.99,h)*(.6+.4*flow));
		c=mix(vec3(.041,.023,.033)*(.5+basalt),vec3(.93,.095,.009),heat);
		EMISSION=vec3(1.,.075+.32*flow,.008)*heat*(1.1+1.6*flow);
	}else{
		c*=.85+.29*local.y;
	}
	ALBEDO=c;
	ROUGHNESS=1.;
}
