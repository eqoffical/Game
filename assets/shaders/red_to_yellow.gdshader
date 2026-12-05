shader_type canvas_item;
// Recolours the red parts of a texture (the HP bar's fill) and leaves greys alone,
// so the HP bar art can be reused for the ammo bar.

uniform vec4 target_color : source_color = vec4(1.0, 0.82, 0.0, 1.0);
uniform float threshold = 0.15;		// how much redder than green/blue a pixel must be
uniform float brightness = 1.3;

void fragment() {
	vec4 c = texture(TEXTURE, UV) * COLOR;
	float redness = c.r - max(c.g, c.b);
	if (redness > threshold) {
		c.rgb = clamp(target_color.rgb * c.r * brightness, 0.0, 1.0);
	}
	COLOR = c;
}
