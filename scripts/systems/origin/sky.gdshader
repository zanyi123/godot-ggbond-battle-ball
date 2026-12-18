shader_type sky;
render_mode use_half_res_pass;
float hash(vec2 p) {
	return fract(sin(dot(mod(p,256.0),vec2(13.47,75.64)))*4375.854);
}
float noise(vec2 p){
	vec2 b=floor(p),f=fract(p);
	f=f*f*(3.0-2.0*f);
	return mix(mix(hash(b),hash(b+vec2(1.,0.)),f.x),mix(hash(b+vec2(0.,1.)),hash(b+vec2(1.,1.)),f.x),f.y);
}
void sky(){
	vec3 d=EYEDIR;
	float h=max(d.y,0.);
	vec3 color=mix(vec3(.83,.96,1.),vec3(.09,.46,.94),pow(h,.52));
	vec2 p=d.xz/(h+.055)*1.9;
	float n=noise(p)*.57+noise(p*2.23)*.26+noise(p*4.8)*.12+noise(p*10.)*.05;
	color=mix(color,vec3(1.,.99,.94),smoothstep(.51,.68,n)*smoothstep(0.,.17,h)*.92);
	vec3 scar=normalize(vec3(.31,.39,-1.));
	float r=distance(d,scar);
	color+=vec3(.53,.29,.13)*exp(-70.*abs(r-.162)) + vec3(.28,.07,.36)*exp(-28.*abs(r-.182));
	color+=vec3(1.,.92,.72)*(.36*exp(-r*9.)+exp(-r*61.));
	COLOR=color;
}
