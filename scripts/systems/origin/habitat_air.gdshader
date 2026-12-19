shader_type spatial;
render_mode cull_disabled,unshaded;
varying vec3 tint;
void vertex(){
	int kind=int(UV2.x+.5);
	float a=UV2.y;
	float cycle=fract(TIME*(.3+.07*sin(a))+a);
	float sway=sin(TIME*2.+a);
	if(kind<2 && int(round(a/2.399963))%3!=0){
		VERTEX.xz+=UV.y*vec2(9.*sway,7.*cos(TIME*4.+a));
		VERTEX.y+=UV.y*15.*sin(a+TIME*6.);
		tint=mix(vec3(3.,1.7,.12),vec3(1.6,.04,.006),UV.y);
	}else if(kind==4 || kind==5){
		VERTEX.x+=UV.y*3.*sway;
		VERTEX.y+=UV.y*(kind==4?6.:24.);
		tint=kind==4?vec3(.38,.19,.06):mix(vec3(.02,.14,.02),vec3(.5,.84,.05),UV.y);
	}else{
		VERTEX.xz+=vec2(sway,cos(a+TIME))*12.;
		VERTEX.y+=(kind==2 || kind==3?1.-cycle:cycle)*167.;
		tint=kind<2?vec3(2.,.35,.012):vec3(.7,.95,1.);
		if(kind==6){tint=vec3(1.9,.93,.13);}
		if(kind==7){tint=vec3(.95,.34,1.8);}
		tint*=sin(cycle*3.14159);
	}
}
void fragment(){ ALBEDO=tint; }
