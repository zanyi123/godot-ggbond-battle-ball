shader_type spatial;
render_mode cull_disabled;
varying vec3 world_pos;
void vertex(){
	world_pos=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
}
void fragment(){
	vec2 p=world_pos.xz*.034;
	float a=sin(p.x*.41+p.y*1.2+TIME*1.6+cos(p.x*.8+TIME));
	float b=sin(p.x*.74-p.y*.87-TIME*1.23+sin(p.y*.8));
	float f=smoothstep(1.55,1.91,a+b);
	float fres=pow(1.-clamp(dot(NORMAL,VIEW),0.,1.),3.);
	ALBEDO=mix(vec3(.018,.42,.54),vec3(.36,.9,.97),fres+.12*b+.2);
	EMISSION=vec3(.53,.97,1.)*(f*.52+.08);
	ROUGHNESS=.22;
}
